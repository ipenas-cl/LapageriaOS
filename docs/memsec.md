# MEM-SEC-01: seguridad de memoria estilo OpenBSD

Rama `mem-sec-01`, desde `25745ba` (main, PR 102: APIC-01). Copihue
`v0.45.47`, sin cambiar el pin. Kernel y programas de usuario en Copihue,
prueba en bash: cero Python.

La idea es la de OpenBSD: ninguna página es a la vez de escritura y
ejecutable (W^X), la pila y los datos no se ejecutan (NX), debajo de cada pila
hay una página sin mapa (guarda), y toda violación falla de forma explícita.
En anillo 3 es un `#PF` que mata solo al proceso infractor. En el mapeador es
un código de error propio. Nada se degrada ni se permite en silencio.

## Lo que ya había (nx.lap, VM-01, EX-04/05, SCHED)

- `nx_init` (después de la IDT, el mismo camino por BIOS y por UEFI: el
  kernel lo hace, no el cargador) mira CPUID `0x80000001` EDX bit 20, prende
  EFER.NXE (MSR `0xC0000080`, bit 11) y lo vuelve a leer. Después parte la
  imagen en 4 KiB (`nx_split`): `.text` queda presente, sin escritura y
  ejecutable; `.data`, `.bss`, el resto de la región de la imagen y los 2 MiB
  bajos llevan W y el bit 63. Prende CR0.WP (bit 16): el kernel tampoco
  escribe su código. Ver [nx.md](nx.md).
- Guardas sin hoja bajo las pilas de anillo 0: siete en la RAM baja
  (`kguard_va`), la de la pila del shell en la vista alta (`0x86000`) y dos
  por ranura (rsp0 y syscall, `kguard_proc_va`, `2 * NPROC = 16`). Un desborde
  ahí es `#PF` que no se puede apilar: `#DF` por IST1 (`kdf_stack`), con
  diagnóstico y `kernel halted`, sin triple fault (`vm kovf`).
- El código de usuario se copia con W+NX y después `protect_in` lo deja en
  `5` (presente, usuario, sin escritura, ejecutable). Datos, bss, E/S, pila y
  heap (syscall 8) son RW+NX. fork comparte el texto de solo lectura tal cual
  y las hojas escribibles como `PTE_COW` de solo lectura.

## Lo nuevo

### 1. EFER.NXE y CR0.WP en BIOS y UEFI

El estado se lee en vivo (`rdmsr(0xC0000080)`, `read_cr0()`, CPUID) y sale en
`memsec`: `nxe=1 wp=1 wx=on cpu_nx=1` por BIOS (etapa 2 de LapageriaOS) y por
UEFI (OVMF + `BOOTX64.EFI`). Sin NX en la CPU, `nx_init` imprime `nx fail
cpuid`, no toca el MSR y **igual** prende CR0.WP; `memsec` dice `nxe=0`,
`cpu_nx=0` y `wx=off` (el bit 63 sería reservado: no hay W^X que hacer
cumplir). No se cae el kernel por eso.

### 2. W^X estricto en el mapeador (`paging.lap`)

`wx_strict` queda en 1 en cuanto `nx_init` confirma EFER.NXE. Desde ahí
`map_in` y `protect_in` llaman a `wx_check(flags)` **antes** de bajar por las
tablas:

| Pedido | Resultado |
|---|---|
| hoja presente con bit 1 (W) y sin bit 63 (NX) | `MAP_E_WX` (18), `wx_map_denied + 1`, sin tabla nueva, sin hoja, sin cambio |
| la guarda de la pila del proceso (`map_user_r`) | `MAP_E_GUARD` (19) |
| todo lo demás | como antes (`MAP_OK` y `MAP_E_EXISTS` .. `MAP_E_ARG`, 11..17) |

`MAP_E_WX` no es `MAP_E_ARG`: los flags están bien formados; lo que se niega es
la política. Ningún camino interno pide W+X: el kernel mapea MMIO con
`0x1B | NX`, las páginas de demanda con `3 | NX`, el código de usuario con
`7 | NX` y lo protege a `5` después de copiarlo, fork conserva el NX de la hoja
del padre. La auditoría de `nx` (`wx=0`) y `memsec` (`wx_leaves=0`) recorren
las tablas activas y lo confirman.

`map_user` (sched.lap) pasa a ser una envoltura de `map_user_r`, que devuelve
el código de `map_in` y además niega la guarda (`proc_guard`).

### 3. Guardas de pila de usuario en todos los caminos

`proc_guard[pi]` es la página sin hoja que hay justo debajo de la pila de
usuario de la ranura:

| Imagen | E/S | Guarda | Pila (tope) | Páginas de la syscall 8 |
|---|---|---|---|---|
| AXE1 (`legacy_fill`) | `0x401000` | `0x40E000` | `0x40F000` (`0x410000`) | `0x402000` .. `0x40D000` |
| AXE2 (`image_fill`) | `0x410000` | `0x411000` | `0x412000` (`0x413000`) | desde `0x413000` |

- Antes el AXE1 tenía un modo sin guarda (pila y E/S juntas en `0x401000`)
  que solo se evitaba con `build_guard = 1`; todos los que llamaban lo ponían.
  Ahora `legacy_fill` arma siempre la guarda y `build_guard` desaparece.
- `legacy_fill` e `image_fill` anotan `proc_guard` **antes** de mapear nada;
  `proc_begin` y `release_proc` la ponen en 0.
- fork: el hijo hereda `proc_guard` y, como `fork_space` solo comparte hojas
  presentes, la guarda tampoco tiene hoja en el hijo.
- exec desde anillo 3 (syscall 30): la guarda vieja se guarda junto con
  `proc_stk` y vuelve si la imagen nueva no se pudo armar; si sale bien, la
  fija `image_fill` o `legacy_fill`.
- La syscall 8 (heap de zona) ya no llegaba a la guarda (`va >= proc_stk -
  0x1000` da -3); la 36 la niega con `MMAP_E_GUARD` y `map_user_r` con
  `MAP_E_GUARD` en cualquier caso.
- El `user` del shell (sin planificador) tiene la pila en `0x40F000` y la
  guarda en `0x40E000` (`ms_guard_now`).

Pilas de anillo 0: no cambian de esquema (contiguas en la RAM baja y en
`kstk_area`, una guarda sin hoja bajo cada una). `memsec` verifica que las 24
siguen sin hoja en las tablas activas (`kguard=24/24`).

### 4. Clasificación del `#PF` (`memsec.lap`, `idt.lap`)

`exc14` llama a `ms_note(err, cr2, rip)` con cada `#PF` de anillo 3 (U/S = 1)
que COW no resolvió, antes de decidir qué hacer con él. `ms_classify` usa el
código de error (bit 0 P, 1 W/R, 2 U/S, 3 RSVD, 4 I/D), CR2 y la hoja de CR2:

| Clase | Condición | Contador |
|---|---|---|
| `guard` | P = 0 y CR2 en `proc_guard` de la ranura en curso | `guard_faults` |
| `nx` | P = 1, I/D = 1 y la hoja de usuario tiene NX | `nx_faults` |
| `wx` | P = 1, W/R = 1, hoja de usuario sin W y sin `PTE_COW` (texto, solo lectura) | `wx_faults` |
| `other` | todo lo demás: NULL, mitad alta del kernel, huecos, RSVD, COW negado por cuota | `other_faults` |

Después sigue el camino de siempre: las demos (`nx`, `hh`, `sched`) usan sus
manejadores; cualquier otro proceso muere solo por `user_kill` (o queda
`PS_DOOMED` hasta que el shell suelte sus candados), sus marcos vuelven al PMM
y el planificador sigue con el siguiente o con el shell. Tras la línea `user
killed pid=... vec=14 ...` sale una propia:

```
user killed pid=1 vec=14 err=0x00000015 addr=0x0000000000412f70
memsec kill kind=nx pid=1 err=0x00000015 cr2=0x0000000000412f70
```

Un `#PF` de anillo 0 no se cuenta: o es una sonda (`nx`, `vm`, `hh`), o la
zona de demanda, o detiene el kernel con diagnóstico.

### 5. Syscall 36 `mem_map(va, prot)`

Una página anónima, en cero, en `0x600000` .. `0x6FFFFF`. `prot`: `PROT_W`
(2) y/o `PROT_X` (4); lectura siempre. La hoja final es `5` más W con
`PROT_W` y más NX sin `PROT_X`. Primero se mapea W+NX (el kernel la pone en
cero por la va del proceso) y después `protect_in` le da los permisos
pedidos: nunca hay una hoja W+X, ni un instante. Toma `LK_ZONE` (como la 8) y
cobra el marco a la zona.

| Valor | Causa |
|---|---|
| `0` | mapeada |
| `-90` `MMAP_E_WX` | PROT_W y PROT_X juntos: `map_in` da `MAP_E_WX`, `wx_map_denied + 1`, sin marco ni tabla |
| `-91` `MMAP_E_GUARD` | la va es la guarda de la pila del proceso |
| `-92` `MMAP_E_BADVA` | sin alinear o fuera de `0x600000..0x6FFFFF` |
| `-93` `MMAP_E_EXISTS` | ya hay una hoja ahí |
| `-94` `MMAP_E_NOMEM` | sin marco o sin lugar en la lista del proceso |
| `-95` `MMAP_E_PROT` | bits de `prot` que no son 2 ni 4 |
| `-96` `MMAP_E_CTX` | sin planificador |
| `-97` `MMAP_E_QUOTA` | la zona llegó a su cuota de marcos |

### 6. Comando `memsec`

```
lapageria> memsec
memsec nxe=1 wp=1 wx=on cpu_nx=1
memsec nx_faults=0 wx_faults=0 guard_faults=0 wx_map_denied=0 other_faults=0
memsec kernel text=rx data=rw+nx bss=rw+nx stack=rw+nx kguard=24/24 wx_leaves=0
memsec user text=rx data=rw+nx bss=rw+nx stack=rw+nx heap=rw+nx guard=unmapped axe1_guard=0x0040e000 axe2_guard=0x00411000 mmap=0x00600000-0x00700000
memsec last kind=none pid=0 err=0x00000000 cr2=0x0000000000000000
```

- Línea 1: EFER.NXE, CR0.WP y CPUID en vivo; `wx=on` si el mapeador hace
  cumplir W^X.
- Línea 2: los contadores. Solo suben.
- Línea 3: las hojas reales (tablas activas) de la primera página de `.text`
  (RX), `.data`, `.bss` y la pila del shell (RW+NX); `bad` si alguna no es la
  esperada. `kguard` = guardas de anillo 0 sin hoja / total; `wx_leaves` = hojas
  W+X en todas las tablas activas (`nx_audit`).
- Línea 4: la política de usuario y las direcciones de las guardas y de la
  ventana de `mem_map`.
- Línea 5: el último `#PF` clasificado.

Subcomandos:

- `memsec test-wx-map`: en anillo 0, con las tablas del shell, pide al
  mapeador una hoja nueva W+X en `0x300000` y después cambiar a W+X una hoja
  W+NX que existe. Las dos tienen que dar `MAP_E_WX` (`wx`) sin hoja nueva ni
  cambio, y `wx_map_denied` tiene que subir 2:
  `memsec test-wx-map map=wx protect=wx denied=2 wx_map_denied=2` y
  `memsec test-wx-map ok` (o `memsec test-wx-map fail <nxe|busy|nomem|map|setup|protect|count>`).
- `memsec plant`: escribe `msnx`, `mswx`, `msguard` y `msmap` en la raíz del
  fs (`memsec plant ok` o `memsec fail <código> plant`).
- Errores: un subcomando desconocido da `memsec fail 2 unknown`; una palabra
  de más da `memsec fail 1 args`. Ninguno imprime estado. Espacios al final no
  son un argumento.

### 7. Programas de prueba (anillo 3, AXE2 del compilador)

| Programa | Qué hace | Esperado |
|---|---|---|
| `src/user/msnx.lap` | deja un `ret` en un arreglo local (la pila) y salta ahí | `#PF` err `0x15` (p user fetch) con CR2 en `0x412xxx`, `kind=nx`, muere solo |
| `src/user/mswx.lap` | escribe un byte en `0x400000`, su propio `.text` | `#PF` err `0x07` (p write user), `kind=wx` |
| `src/user/msguard.lap` | fork; el hijo baja por la pila con una recursión de marcos de ~2 KiB hasta la guarda; el padre hace wait (código 270 = `EXIT_KILLED + 14`) y después desborda la suya | dos `#PF` err `0x06` (np write user) con CR2 en `0x411xxx`, `kind=guard`; el padre sobrevive al hijo |
| `src/user/msmap.lap` | syscall 36: W+X, la guarda, fuera de rango, prot malo, RW (escribe y relee), la misma va otra vez, RX | `-90`, `-91`, `-92`, `-95`, `0` (`rw=90`), `-93`, `0`; nadie muere |

Cada uno imprime `<nombre> survived` y sale con 1 si su violación no lo mató.
El Makefile los compila con `copihue --flat 0x400000 --axe2 --sizes`, exige
`text_bytes=4096 memsize=4096 data=0 bss=0` y los mete en `user_imgs.lap`
(`msnx_fill`, ...).

## Prueba: `tests/qemu_memsec01_test.sh`

`make qemu-memsec01-test`, también en `make qemu-test`. Dos arranques con el
mismo guion: BIOS (`-cpu qemu64`, disco de datos IDE) y UEFI (OVMF, q35, la ESP
en virtio-blk y un disco SATA en un AHCI para `fs`). Sin OVMF falla, salvo
`MEMSEC01_NO_UEFI=1`, que lo dice con un `SKIP`.

1. El arranque dice `nx efer on`, `nx wp on` y `hh on text=`.
2. `memsec`: `nxe=1 wp=1 wx=on cpu_nx=1`, contadores en 0, kernel `text=rx`,
   `data`/`bss`/`stack=rw+nx`, `kguard=24/24`, `wx_leaves=0`, la línea de
   usuario exacta y `last kind=none`.
3. `memsec foo` → `memsec fail 2 unknown`; `memsec test-wx-map extra` y
   `memsec plant x` → `memsec fail 1 args`, sin estado; `memsec   ` es el
   estado.
4. `memsec test-wx-map`: `map=wx protect=wx denied=2`, `ok`; `wx_map_denied=2`.
5. `fs format` y `memsec plant`.
6. (a) `exec msnx`: el kill con err `0x15` y CR2 en la pila, `kind=nx`, un
   solo kill; `nx_faults=1`; `last kind=nx` con la misma CR2.
7. (b) `exec mswx`: err `0x07` en `0x400000`, `kind=wx`; `wx_faults=1`.
8. (c) `exec msguard`: el hijo (su pid sale de `msguard parent child=N
   code=270`) y el padre mueren con err `0x06` y CR2 en `0x411xxx`,
   `kind=guard`; el kill del hijo va antes del wait del padre; dos kills;
   `guard_faults=2`.
9. (d) `exec msmap`: `wx=-90`, `grd=-91`, `bad=-92`, `prt=-95`, `w=0`,
   `rw=90`, `agn=-93`, `x=0`, `done`; ningún kill; `wx_map_denied=3`.
10. `echo`, el PIT avanza, `nx` (sondas, sus dos procesos de anillo 3 que
    ejecutan pila y datos, `audit wx=0`), `memsec` con `nx_faults=3` (1 + los 2
    de `nx`), `wx_faults=1`, `guard_faults=2`, `wx_map_denied=3`,
    `other_faults=0`; `fs ls`; ningún `kernel halted`, `#DF` ni `survived` en
    toda la serie.

Resultado: 10 `ok` por BIOS, 10 por UEFI y `PASS qemu_memsec01_test (BIOS y
UEFI)` en `mem-sec-01` ([memsec01-vs-mem-sec-01.log](memsec01-vs-mem-sec-01.log)).
Contra la base `25745ba` (compilada en `/tmp/memsec01-base` con el mismo
Copihue, borrada después) falla con salida 1 en el paso 2
([memsec01-vs-base-25745ba.log](memsec01-vs-base-25745ba.log)):

```
FAIL: [bios] falta la línea 'memsec nxe=1 wp=1 wx=on cpu_nx=1' (memsec|unknown command: memsec (try 'help')|lapageria> )
```

## Lo que falta

- SMEP/SMAP (CR4 bits 20/21): el kernel todavía puede ejecutar o leer
  páginas de usuario. Las syscalls validan punteros a mano (`uptr_range_ok`).
- `mprotect` sobre páginas existentes y liberar páginas de `mem_map`
  (`munmap`): hoy viven hasta el exit.
- ASLR: las direcciones de imagen, pila y guarda son fijas.
- Guardas de pila de kernel con detección propia: hoy un desborde es `#DF`
  con diagnóstico y alto, no se atribuye a una clase.
