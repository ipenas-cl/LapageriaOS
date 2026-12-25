# COW-01: copia en escritura en fork

Rama `cow-01`, desde `41128de` (main, PR 84: DTRACE-01). Sin push ni PR. Pin
de Copihue sin cambios (v0.45.34). Detalle en `docs/exec.md`, «Copia en
escritura (COW-01)», y `docs/zonas.md`, «Cuota».

## Paso 0: inventario (cómo estaba en `41128de`)

- **PMM** (`pmm.lap`): bitmap de 32768 marcos (128 MiB) más `pmm_given`
  (marcos entregados). `free_page` ya distinguía align, range, double y
  notowned; sin contador de referencias. La cuota se descontaba de la
  `charge_zone` del momento de liberar.
- **fork** (`fork.lap`): `fork_page` tomaba un marco nuevo por cada hoja de
  usuario del padre y la copiaba por `fork_buf` cambiando CR3. Cada marco y
  cada tabla quedaban en `proc_pages` del hijo (32 por proceso).
- **#PF** (`idt.lap`, `exc14`): sondas de `nx`, `vm` y `hh`; de anillo 3,
  `user_kill`; de anillo 0, `demand_map` en la zona de demanda o kernel
  detenido. CR0.WP prendido (`nx.lap`): una escritura del kernel a una hoja de
  solo lectura también es #PF.
- **Salida** (`sched.lap`, `release_proc`) y exec (`fork.lap`): `free_page`
  de cada página de la lista.
- **Zonas** (`zone.lap`, `zman.lap`): `zone_room`, `zone_account_alloc` y
  `zone_account_free` sobre `zone_pages`; `zone_sys_set` puede mover un
  proceso de la global a otra zona.
- **Sondas** (`trace.lap`): 3 `pf` en la entrada de `exc14`, 5 `pg-alloc` en
  `alloc_from`, 6 `pg-free` en `free_page`.
- **Prueba** `tests/qemu_fork_test.sh`: copia, wait, exec, `fork nomem`,
  cuota de fork en una zona de 9 páginas.

## Qué se hizo

1. **Refcount** (`pmm.lap`): `pmm_ref` `[u8; 32768]` y `pmm_zone`
   `[u8; 32768]` en la `.bss`. `alloc_from` deja 1; `pmm_ref_inc`,
   `pmm_unref(pa, &left)`, `pmm_refs`. Tope 255 con `PMM_E_REFMAX`, nunca da
   la vuelta; `free_page` de un compartido es `PMM_E_SHARED`; un `pmm_unref`
   de más es `PMM_E_DOUBLE` con `left = -1`. El marco vuelve a la zona que lo
   pagó. `release_proc` y exec usan `pmm_unref`.
2. **fork comparte** (`fork_page`): referencia, `track`, hoja del hijo y,
   si era escribible o COW, RW = 0 y `PTE_COW` (bit 9) también en el padre
   (`protect_in` hace `invlpg`; fork recarga CR3 al final).
3. **`cow_fault`** (`vm.lap`), primero en `exc14`: P = 1 y W = 1 en una hoja
   COW del proceso en curso (U/S = 1, o 0 cuando una syscall escribe en el
   búfer del proceso). 1 referencia: escribible sin copiar. Más: marco nuevo
   cobrado a la zona, copia de 4 KiB por `cow_buf`, `proc_pages` actualizada,
   `pmm_unref` del viejo. Sin cuota o sin marcos: `cow deny ... why=quota|nomem`
   y `user_kill` (código 270) solo del que escribe.
4. **Métricas**: syscall 33 `mem_stat(sel, va)` solo para la zona global
   (-80 `MSTAT_E_DENIED`, -81 selector, -82 sin mapa, -83 marco que no es del
   PMM) y `fork cow` en el shell.
5. **Prueba** `tests/qemu_cow_test.sh` (`make qemu-cow-test`, en `make
   qemu-test`) con `src/user/cow.lap` y `src/user/cowq.lap`.

## Contabilidad de cuota

`zone_pages` cuenta marcos físicos. fork cobra solo las tablas del hijo (4
para un AXE2); las páginas compartidas siguen cobradas a quien las pagó
(`pmm_zone`). Una copia COW es un marco nuevo cobrado a la zona del que
escribe: ahí se hace cumplir el tope. Un marco vuelve a su zona una sola vez,
cuando lo suelta la última referencia: sin fugas y sin `zone_pages` negativo.
En la prueba (c) la zona queda en `pag=0` y el pool igual.

## Decisiones y cosas que se notaron

- `free_page` niega un marco compartido en vez de restar: liberar a mano un
  marco que otro usa dejaría un alias. Solo `pmm_unref` suelta referencias.
- La zona por marco (`pmm_zone`) corrige además un caso viejo: un proceso que
  pasaba de la global a otra zona (syscall 9) descontaba de esa zona páginas
  que nunca le cobró.
- Si fork falla a mitad, una hoja COW del padre con 1 referencia se vuelve
  escribible en la siguiente escritura, sin copia.
- `zona.lap` (ztest) barre las syscalls desde una zona: ahora espera -80 para
  la 33 (antes de esto `make qemu-test` fallaba en «zone syscall flood»).
- `exit ... freed=` cuenta las páginas que el proceso soltó, compartidas o no;
  las pruebas con números exactos (`freed=7`, `9`, `10`) no hacen fork y no
  cambian.

## Tamaños

Copihue v0.45.34, `make all`.

| | `41128de` | COW-01 |
|---|---|---|
| `stage2.bin` | 2521 B | 2521 B (tope 4096) |
| `kernel.bin` | 811573 B | 857158 B, 1675 sectores (tope 8192) |
| `.bss` | 1050673 B | 1116209 B (+65536) |
| fin de imagen | `0x5c6a66` | `0x5e1c77` (tope `0x800000`) |
| `cow` (AXE2) | — | texto 3993 B, 3 páginas (texto, datos, bss) |

## Verificación contra la base

`tests/qemu_cow_test.sh` copiado a un worktree en `41128de`
(`/tmp/cow01-base-check`, borrado después): **falla** con `FAIL: fork plant no
escribió cow en la raíz: falta [fs file cow]` (la base no tiene `cow` ni
`cowq`, ni la syscall 33, ni `fork cow`, y su fork copia cada página). En
`cow-01`: **pasa**, 7 `ok`.

## Batería

`make qemu-test` completo (UEFI incluido): **332 `ok`, 0 `FAIL`, 0 `SKIP`**,
salida 0. Las apariciones de «FAIL» dentro de líneas `ok` son las que la prueba
de UEFI espera a propósito.

## Pedidos a Copihue

Ninguno: v0.45.34 compiló todo sin cambios; `docs/PEDIDOS_COPIHUE.md` sin
cambios.
