# VM-01: memoria virtual y paginación (etapa 3)

Rama `vm-01-paginacion`, base `main` 9d1020d (IDT-01). Copihue v0.45.6
(`COPIHUE_COMMIT`, sin cambios). Sin push ni PR.

Línea base antes de tocar nada (`make all` + `make qemu-test` sobre 9d1020d):
**236 `ok`**, sin FAIL, con las pruebas UEFI (OVMF presente). `kernel.bin`
535886 B, `stage2.bin` 1990 B.

Final: **243 `ok`** en `make all qemu-test` (sobre `3f2cbf9`, exit 0) (incluye `qemu-uefi-test` y
`qemu-uefi-blk-test`), sin FAIL. Detalle abajo.

## Commits

| Commit | Qué |
|---|---|
| `bc06899` | PMM: códigos distintos, bitmap de marcos entregados, `pmm edge` |
| `a39b85a` | `map_in`/`unmap_in`/`protect_in` con códigos, sin pisar hojas, `vm map` |
| `4d0ee23` | `#PF` de anillo 0 con diagnóstico completo, NULL sin mapa, `vm null`, `tests/qemu_vm_test.sh` |
| `baa121c` | Ataque `'h'` (hlt desde anillo 3) en `zatk` |
| `a08dba6` | Guardas bajo las pilas de anillo 0 y pila IST1 para `#DF`, `vm kguard`, `vm kovf` |
| `3f2cbf9` | `stage2_big_test.sh`: comparar el MiB entero con una carga de alto |
| (último) | Docs: RESUMEN, CHANGELOG, `docs/nx.md`, `docs/higher-half.md`, README |

**Un tropiezo, dicho claro.** Entre pasos corrí solo las baterías afectadas
(shell, vm, atk1, axe2, big, zswitch, iso, trace), no `make qemu-test` entero.
La primera corrida completa (con el paso 4 hecho) dio 241 `ok` y falló la
última prueba, `stage2_big_test.sh`: `FAIL (stage2 big): kernel.bin (553925
bytes) y .bss (463028) no dejan un trozo de 64 KiB que comparar`. La línea
base tenía solo ~2,6 KiB de margen (`kernel.bin` + `.bss` ≈ 980 418 de 983 040)
y ya el commit `bc06899` (+8 KiB de bitmaps) lo pasa. O sea: los commits
`bc06899` a `a08dba6` no pasan esa última prueba; `3f2cbf9` en adelante sí.
No se achicó el kernel ni se borró la comprobación: la prueba ahora compara
los 16 trozos (antes 1 a 5) con una carga que no escribe memoria y sigue
exigiendo que el kernel real de 2048 sectores llegue al prompt.

## Qué se hizo (archivo y función)

### 1. PMM (`src/kernel/copihue/pmm.lap`)

- Constantes con nombre (`const`, Copihue las tiene desde v0.44.3):
  `PMM_OK`=0, `PMM_E_ALIGN`, `PMM_E_RANGE`, `PMM_E_DOUBLE`, `PMM_E_NOTOWNED`,
  `PMM_E_NOMEM`, `PMM_E_QUOTA`; `pmm_err_name` las imprime.
- `free_page` devuelve uno de ellos. Antes devolvía 0 igual para mal alineado,
  fuera de rango y doble liberación.
- Segundo bitmap `pmm_given`: `alloc_from` marca el marco que entrega y
  `free_page` solo acepta marcos marcados. Antes `free_page(0x400000)` (página
  de la imagen, reservada por `pmm_reserve_image`) o de un hueco no usable del
  E820 metía ese marco al pool (el bit libre estaba en 0 y se leía como
  "asignado"). Ahora es `PMM_E_NOTOWNED` y el pool no cambia.
- `alloc_page`/`alloc_low_page`/`alloc_high_page` siguen dando pa o 0 (el marco
  0 nunca se gestiona) y dejan el motivo en `pmm_last_err` (`PMM_OK`,
  `PMM_E_NOMEM` o `PMM_E_QUOTA`).
- `alloc_from` salta de a 64 páginas los qwords del bitmap en cero. Sin esto
  el agotamiento de `pmm edge` (≈32 000 `alloc_page` seguidos) era cuadrático.
  El orden de asignación no cambia (sigue siendo el primer libre desde `lo`).
- Llamadores: `release_proc` (`sched.lap`) compara con `PMM_OK` e imprime
  `pmm free fail pa=... err=...` si un marco registrado no vuelve;
  `zone_sys_alloc` (`zone.lap`) usa `pmm_last_err` para dar `-1` (cuota) o
  `-3` (sin memoria) en vez de volver a mirar la cuota; `pmm_test` y
  `pmm_test_high` comparan con `PMM_OK`/`PMM_E_DOUBLE`. Las llamadas que
  ignoran el resultado (`take_page`, `paint_secret`, `demand_map`,
  `zone_sys_alloc` tras `track`) liberan un marco recién tomado; ninguna
  compara con el 0 viejo (`grep -rn free_page src/`).
- `pmm edge` (`pmm_edge` y ayudantes `e820_usable`, `pmm_e820_hole`,
  `pmm_edge_drain`, `pmm_edge_refill`, `pmm_edge_quota`).

### 2. map/unmap (`src/kernel/copihue/paging.lap`)

- `MAP_OK`=0 y `MAP_E_EXISTS`, `MAP_E_NOTMAPPED`, `MAP_E_BADVA`,
  `MAP_E_NODIR`, `MAP_E_HUGE`, `MAP_E_NOMEM`, `MAP_E_ARG` (de 11 en adelante
  para no cruzarse con los `PMM_E_*`); `map_err_name`.
- `map_in` ya no pisa una hoja presente: `MAP_E_EXISTS`. Separa va inválida,
  directorio ausente, página grande y sin memoria para la tabla (el motivo
  fino queda en `pmm_last_err`). `MAP_E_ARG` para `root`/`pa` negativos o sin
  alinear (antes `pa` sin alinear se truncaba en silencio). Una va positiva no
  canónica (`>= 1 << 47`) antes se indexaba igual; ahora es `badva` (`va_ok`).
- Tabla nueva: `| 3` en la mitad alta, `| 7` en la baja.
- `unmap_in(root, va, pa_out)`: `MAP_E_NOTMAPPED` si la hoja no estaba
  presente (antes devolvía 1) y el marco que estaba en `*pa_out` para que el
  llamador lo libere. `unmap_page(va, pa_out)` igual.
- `protect_in(root, va, flags)`: cambia permisos conservando el marco.
  `copy_user`, `build_image` (`sched.lap`) y `enter_user` (`usermode.lap`)
  "remapeaban" el código a 5 con `map_in`; con `map_in` sin pisar eso tenía
  que ser una operación aparte.
- `map_ident(va, flags)` para MMIO en identidad (`ahci.lap`, `net.lap`,
  `nvme.lap`): pedir de nuevo el mismo mapeo es `MAP_OK`; mapeado a otro
  marco sigue siendo `MAP_E_EXISTS`.
- Ayudantes `pte_pa` (física de una entrada sin el bit 63), `map_walk`,
  `map_leaf_slot` (punteros de salida, `*i64`).
- Llamadores actualizados: `map_user`, `paint_secret`, `copy_user`,
  `build_image` (sched), `enter_user` (usermode: además exige
  `MAP_E_NOTMAPPED` al quitar la guarda `0x40E000`, que nadie mapeó),
  `pmm_test_high` (se mudó a `paging.lap`: ver Pedidos), `demand_map`, ahci,
  net, nvme. `nx.lap`, `hh.lap`, `exec.lap` y `zone.lap` no llaman a
  `map_in`/`unmap_in` (zone pasa por `map_user`, que sigue devolviendo 1/0).
- `vm map` (`vm_map_test`, `src/kernel/copihue/vm.lap`, archivo nuevo).

### 3. `#PF` de anillo 0 (`idt.lap`, `paging.lap`, `nx.lap`, `hh.lap`)

- `pf_line(err, cr2, rip)` y `pf_err_text(err)` (`idt.lap`): `err=0x... (np
  write kernel) cr2=<64 bits> rip=<64 bits>`. Bits 0..4: `p`/`np`,
  `read`/`write`, `user`/`kernel`, `rsvd`, `fetch`. `exc_report` y
  `nx_report` la usan; las demás excepciones suman ` rip=`. `cpu_fault` y
  `exc_report` reciben `rip`. `nx_ok_fault` imprime CR2 en 64 bits y el texto.
- `demand_map` solo en `demand_zone` (`0x200000`..`0x7FFFFFF`) y devuelve un
  código. Fuera: `cpu_fault` imprime `kernel #PF not demand-mapped: <código>`
  y `kernel halted`.
- `nx_split` deja la página 0 sin hoja en la identidad baja. Esto no estaba
  en el pedido tal cual, pero era necesario: la auditoría mostró que la página
  física 0 estaba **mapeada** (la tabla baja cubre los 512 marcos), así que
  leer NULL en anillo 0 ni siquiera fallaba: devolvía el byte del IVT
  (`0x53`, ver la línea FAIL de abajo). Se buscó en `src/` que nada lea la
  página 0 (IVT/BDA) después de `nx_init`.
- Sonda de `vm`: `vm_probe`, `vm_ctx`, `vm_kernel_fault` y el caso nuevo en
  `exc14`, igual que `nx_probe`/`hh_probe`. `vm null` (`vm_null_test`) y
  `vm nullhalt` (`vm_null_halt`, sin sonda).

### 4. Guardas de las pilas del kernel (`nx.lap`, `gdt.lap`, `idt.lap`)

Hecho. `kguard_va` lista la página más baja de cada pila de anillo 0
(`0x58000`, `0x60000`, `0x68000`, `0x70000`, `0x78000`, `0x81000`) y la de la
pila del shell (`0x86000`); `nx_split` las deja sin hoja en `kern_low_pt`, y
`0x86000` también en `kern_hh_pt` (el shell usa la vista alta). Como las pilas
son contiguas, cada una pierde 4 KiB (la de 32 KiB queda en 28, la del shell
en 36). `kdf_stack` (8 KiB en la `.bss`, mitad alta compartida) es
`TSS.ist1` (`gdt_load`) y la puerta 8 lleva `ist=1` (`idt_init`). `vm kguard`
y `vm kovf` (`vm.lap`).

### Ataque `'h'` (`src/user/ataque.lap`, `tests/qemu_atk1_test.sh`)

`hlt` desde anillo 3 en `attack()`. `exc_run h 13 0x00000000 'f4'`: `user
killed pid=1 vec=13 err=0x00000000 addr=` RIP dentro del programa, byte `F4`
en `build/ataque.axe` en ese RIP, `zone exec ok`, y al final `echo vivo2`.
Los ataques de base pasan de 16 a 17. `zatk`: 2272 → 2294 bytes de 4080.

## Qué prueba cubre cada cosa y la línea FAIL contra el código viejo

"Código viejo" = el commit anterior a cada cambio, compilado con
`git stash push -- src/` (las pruebas nuevas quedan), corriendo la prueba nueva
una vez. Donde el comando nuevo no existe en el código viejo, la línea FAIL
dice solo que falta la salida; por eso en los pasos 3 y 4 se corrió también
una segunda variante: los comandos nuevos con **solo el arreglo** quitado, que
muestra el defecto real.

| Prueba | Línea que exige | FAIL contra el código viejo |
|---|---|---|
| `qemu_shell_test.sh`, `pmm edge` | `pmm edge zero -> notowned`, `align -> align`, `range -> range`, `negative -> range`, `free -> ok`, `double -> double`, `image -> notowned`, `e820 -> notowned`, `quota -> quota`, `nomem -> nomem`, y `pmm edge ok frames=N hole=0x...` (N > 256, hueco entre 1 y 128 MiB) | `FAIL: pmm edge: missing 'pmm edge zero -> notowned'` (el kernel viejo toma `pmm edge` como `pmm`) |
| `qemu_shell_test.sh`, `vm map` | `vm map exists=exists notmapped=notmapped badva=badva nodir=nodir huge=huge nomem=nomem`, `vm map ok unmap=frame invlpg=fault kpde=3 va=... free=N` y la línea del `#PF` en esa va después del unmap | `FAIL: vm map: result codes line missing or wrong` |
| ídem, mutación | sin el `invlpg` de `unmap_in` (solo esa línea quitada, a propósito) | `FAIL: vm map: vm map fail stale tlb read=0x000000aa`: la TLB seguía dando A tras el unmap. Se restauró |
| `qemu_shell_test.sh`, `pf` | `exception: vector 14 #PF page fault err=0x00000000 (np read kernel) cr2=0x0000000000200000 rip=0xffffffff80......` | `FAIL: page fault did not report cr2=0x200000` (formato viejo) |
| `qemu_shell_test.sh`, `nx`/`hh`/`user` | las líneas `nx ok ...` y `exception: ...` con texto, CR2 de 64 bits y RIP (expectativas cambiadas, no borradas) | (mismo arranque; el primer FAIL fue el de `pf`) |
| `qemu_shell_test.sh`, `vm null` | `vm ok null err=0x00000000 (np read kernel) cr2=0x0000000000000000`, `vm ok null pte=0 demand=badva` y la línea del `#PF` con cr2 0 y RIP del kernel | (no llega: falla antes en `pf`) |
| `qemu_vm_test.sh` caso 1, `vm nullhalt` | `exception: vector 14 ... (np read kernel) cr2=0x0000000000000000 rip=0xffffffff80......`, `kernel #PF not demand-mapped: badva`, `kernel halted`, sin prompt, QEMU vivo | todo viejo: `FAIL: vm nullhalt did not run`. Solo sin el arreglo (`nx/paging/idt/hh` de antes, `vm.lap` nuevo): `FAIL: NULL read in ring 0 returned a value: page 0 was mapped`, con `vm null survived 0x00000053` en la serie |
| `qemu_atk1_test.sh`, ataque `h` | `user killed pid=1 vec=13 err=0x00000000 addr=0x00000000004.....` y `f4` en ese RIP | `FAIL: attack h SURVIVED: the kernel did not deny it`. Ojo: con el `ataque.lap` viejo, que no conoce el modo `h`; el kernel ya daba `#GP` a `hlt` en anillo 3. Esta prueba agrega cobertura, no corrige un fallo |
| `qemu_shell_test.sh`, `vm kguard` | `vm ok kguard err=0x00000000 (np read kernel) cr2=0x0000000000060000 guards=8 ist1=0xffffffff80......` | `FAIL: vm kguard: no 'vm ok kguard err=0x00000000 (np read kernel) cr2=0x0000000000060000 guards=8 ist1=...'` |
| `stage2_big_test.sh`, carga de alto | `ok   stage2 big: 2048 sectores (1 MiB) de una carga de alto copiados a 0x400000, los 16 trozos de 64 KiB coinciden y RIP está en la carga` | No es un arreglo del kernel: la prueba vieja con el kernel nuevo daba el FAIL de arriba. No se corrió contra una etapa 2 rota a propósito |
| `qemu_vm_test.sh` caso 2, `vm kovf` | `exception: vector 8 #DF double fault err=0x00000000 rip=0xffffffff80......` y `kernel halted`, sin triple fault | todo viejo: `FAIL: vm kovf: the shell came back` (comando inexistente). Solo sin guardas ni IST (lazo de guardas y `ist=1` quitados a mano, luego restaurados): `FAIL: vm kovf: qemu exited (triple fault?)` |

Notas de las pruebas:

- `huge`: después de `nx_split` no queda ninguna página de 2 MiB en las tablas
  del arranque (la auditoría sigue en `huge=0`). `vm map` pone una de paso en
  una ranura vacía del PD bajo (física 0, supervisor, NX, nunca se lee) para
  probar `MAP_E_HUGE` en `map_in`, `unmap_in` y `protect_in`, y la borra.
- `nodir`: PML4[1] no existe en las tablas del arranque.
- `nomem`: agota `alloc_low_page` (ventana de 2 MiB), mapea en una ranura sin
  tabla, comprueba `MAP_E_NOMEM` con `pmm_last_err == PMM_E_NOMEM` y que el PD
  no cambió, y devuelve los marcos. Sin interrupciones mientras dura.
- `kpde=3`: la tabla nueva de `0xFFFFFFFF80200000` (PD alta [1], vacía desde
  el arranque) entra sin bit de usuario; se borra y se libera al terminar.
- `quota` en `pmm edge`: usa una ranura de zona libre, de paso (viva, tope 0),
  y la deja como estaba. No hay zona de verdad con cuota 0.
- `pmm edge` y `vm map` exigen que `pmm_free` vuelva al valor de antes.
- `nx_audit` y los ataques siguen igual: `nx ok audit`/`hh ok audit` con `wx=0`
  y `huge=0`; hay 9 hojas menos (página 0 y 8 guardas). `qemu_atk1_test.sh` y
  `qemu_axe2_test.sh` pasan.

## Qué NO se hizo / límites

- La página nula y las guardas dependen de `nx_split`: si la CPU no tiene NX
  (`nx fail cpuid`), queda la página de 2 MiB del arranque con todo mapeado.
  QEMU `-cpu qemu64` tiene NX; no se probó una CPU sin NX.
- La guarda solo protege contra desbordes que tocan la página de guarda. Un
  marco de más de 4 KiB que salta la guarda sin tocarla sigue siendo posible
  en código que no sondea la pila (Copihue v0.44.2 sondea los prólogos de
  marcos grandes; no se revisó todo el kernel).
- No hay pila IST para NMI ni `#MC`; solo `#DF`.
- `pmm_test_high` se mudó de `pmm.lap` a `paging.lap` porque usa `MAP_OK`.
- No se tocó `docs/seguridad.md` (PR 61) ni el tag `legacy-tempo`.
- No se migraron a `const` los demás números mágicos del kernel.
- `vm nullhalt` y `vm kovf` detienen la máquina a propósito (como `ud2`).

## Pedidos a Copihue · Lenguaje

1. **`const` de módulo visible antes de su línea.** Las funciones y los
   globales del espacio plano se ven desde cualquier archivo, sin importar el
   orden; las constantes solo desde su línea para abajo. `pmm.lap` va antes
   que `paging.lap`, así que `pmm_test_high` no podía nombrar `MAP_OK`:

   ```copihue
   // a.lap (importado primero)
   fn f() -> i64 { return B_OK; }   // error: use of undeclared variable 'B_OK'
   // b.lap
   const B_OK = 0;
   ```

   Se resolvió moviendo la función a `paging.lap`. Se pide el mismo alcance
   que las funciones en el espacio plano (o un error que lo diga).
2. Nada más hizo falta: `const`, punteros de salida (`fn f(out: *i64)` con
   `f(&x)` sobre un local `i64`), `&arr[i]` como `*u64`, `arr as *u64` y
   `0 as *u64` compilaron y se probaron en QEMU.

## Tamaños

| | Antes | Después |
|---|---|---|
| `stage2.bin` | 1990 B | 1990 B (sin cambios: no se tocó la etapa 2) |
| `kernel.bin` | 535886 B | 553925 B (+18039: `vm.lap`, `pmm edge`, mensajes, `zatk` más grande embebido) |
| `.bss` | — | 463028 B (incluye `pmm_given` 4 KiB, `pmm_edge_map` 4 KiB, `kdf_stack` 8 KiB); fin de imagen `0x4f8479` < `0x600000` |
| `zatk` (`ataque.axe`, texto) | 2272 B | 2294 B (tope 4080) |

`scripts/chksizes.sh` pasa (lo corre `make all` para `pag2`, `atk2`, `cal` y
`ataque`).

## Cuenta final

`make all qemu-test` sobre `3f2cbf9` (el commit de docs no toca código):
exit 0, **243 `ok`** (antes 236), 0 SKIP. `qemu_uefi_test` y
`qemu_uefi_blk_test` corrieron dentro (OVMF presente) y pasaron. Diferencia:

- `qemu_shell_test.sh`: 36 → 40 (`pmm edge`, `vm map`, `vm null`, `vm kguard`).
  Las líneas de `pf`, `nx`, `hh` y `user` siguen, con el formato nuevo.
- `qemu_vm_test.sh` (nuevo): 2 (`vm nullhalt`, `vm kovf`).
- `stage2_big_test.sh`: 1 → 2.
- `qemu_atk1_test.sh`: siguen 4 líneas `ok`; la primera ahora cuenta 17
  ataques (con `h`).

Las dos líneas con la palabra "FAIL" del log son `ok` que la citan (`sin
FAIL`, `uefi: FAIL step=0x00000004 ... apaga y no finge un arranque`), igual
que en la línea base.
