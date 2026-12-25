# MEM-SEC-01: seguridad de memoria estilo OpenBSD (W^X, NX, guardas, `#PF` clasificado)

Rama `mem-sec-01`, desde `25745ba` (main, PR 102: APIC-01). Sin push ni PR.
Pin de Copihue sin cambios (`COPIHUE_COMMIT ?= v0.45.47`). Sin Python: kernel
y programas de usuario en Copihue, prueba en bash. Archivo nuevo
`src/kernel/copihue/memsec.lap` (después de `vm.lap`); cambios en
`paging.lap`, `nx.lap`, `sched.lap`, `fork.lap`, `exec.lap`, `idt.lap`,
`usermode.lap`, `lock.lap`, `shell.lap`, `kernel.lap` y el Makefile. Detalle
en `docs/memsec.md`.

## Qué hay

- **EFER.NXE y CR0.WP** activos por BIOS y por UEFI (`memsec`: `nxe=1 wp=1
  wx=on cpu_nx=1` en los dos). Sin NX en la CPU: WP igual, `nxe=0 wx=off`.
- **W^X en el mapeador**: `map_in`/`protect_in` con W y sin NX → `MAP_E_WX`
  (18), sin tabla ni hoja, `wx_map_denied + 1`. La guarda → `MAP_E_GUARD` (19).
- **Guardas** bajo la pila de todo proceso de usuario (`proc_guard`: `0x40E000`
  AXE1, `0x411000` AXE2): exec, fork (heredada, sin hoja en el hijo), exec
  desde anillo 3 y demos. `build_guard` desaparece. Pilas de anillo 0: las 24
  guardas de siempre, verificadas (`kguard=24/24`).
- **`#PF` de anillo 3 clasificado** (`guard`, `nx`, `wx`, `other`) por error
  code, CR2 y la hoja; contador por clase; muere solo el infractor con
  `memsec kill kind=...`.
- **Syscall 36 `mem_map(va, prot)`**: RW+NX, RX o R; W+X -90, guarda -91,
  rango -92, repetida -93, sin marco -94, prot -95, sin contexto -96, cuota -97.
- **`memsec`**, `memsec test-wx-map`, `memsec plant`; `memsec fail 2 unknown`,
  `memsec fail 1 args`.

## `tests/qemu_memsec01_test.sh`

`make qemu-memsec01-test`, también en `make qemu-test`. **10 `ok` por BIOS, 10
por UEFI y `PASS qemu_memsec01_test (BIOS y UEFI)`**
(`docs/memsec01-vs-mem-sec-01.log`): estado inicial, argumentos,
`test-wx-map`, (a) `msnx` err 0x15 en la pila → `nx_faults=1`, (b) `mswx` err
0x07 en `0x400000` → `wx_faults=1`, (c) `msguard` hijo de fork y padre err
0x06 en `0x411xxx` → `guard_faults=2`, (d) `msmap` -90/-91/-92/-95/0/-93/0 →
`wx_map_denied=3`, y después echo, PIT, `nx` (audit wx=0) y contadores exactos
sin `kernel halted` ni `#DF`.

**Contra la base `25745ba`** (compilada en `/tmp/memsec01-base` con el mismo
Copihue, borrada después) **falla** con salida 1
(`docs/memsec01-vs-base-25745ba.log`):

```
FAIL: [bios] falta la línea 'memsec nxe=1 wp=1 wx=on cpu_nx=1' (memsec|unknown command: memsec (try 'help')|lapageria> )
```

## Batería

`make all && make qemu-test` (OVMF de Homebrew, UEFI incluido,
`/usr/sbin:/sbin` en el PATH): **516 `ok`, 0 `FAIL`, 0 `SKIP`**, salida 0; 20
`ok` son de `qemu_memsec01_test.sh`. Los cuatro «FAIL» están dentro de líneas
`ok` (las `uefi: FAIL step=...` esperadas y «sin FAIL» de la prueba de CPU).
Una corrida anterior se cortó a los 10 min por el tope del entorno (138 `ok`,
0 FAIL hasta ahí), no por la prueba.

## Tamaños

| | base `25745ba` | `mem-sec-01` |
|---|---|---|
| `boot.bin` | 512 B | 512 B |
| `stage2.bin` | 2490 B | 2490 B |
| `kernel.bin` | 1174770 B (2295 sectores) | 1204335 B (2353 sectores) |
| `.bss` | 1182328 B en `0x51f000` | 1182328 B en `0x527000` |
| fin de imagen | `0x63fa78` | `0x647a78` (tope `0x800000`) |
| `lapageriaos.img` | 4198912 B | 4198912 B |


# ACPI-01: RSDP, RSDT/XSDT y MADT por BIOS y por UEFI

Rama `acpi-01`, desde `25745ba` (main, PR 102: APIC-01). Sin push ni PR.
Pin de Copihue sin cambios (`COPIHUE_COMMIT ?= v0.45.47`). Sin Python: kernel
y cargador UEFI en Copihue, prueba en bash. Un archivo fuente nuevo,
`src/kernel/copihue/acpi.lap` (31 `.lap` versionados en
`src/kernel/copihue`), importado después de `apic.lap`; cambios en
`kernel.lap`, `shell.lap`, `stage2.lap` y `loader.lap`. Detalle en
`docs/acpi.md`.

## Qué hay

- **Bootinfo** en `0x81C0` (magic `"LPBI"`, versión 1, RSDP, GUID,
  firmware): la etapa 2 lo escribe con firmware 1 y RSDP 0; el cargador UEFI
  con firmware 2 y el RSDP de la ConfigurationTable. El kernel lo copia al
  entrar a `kmain`.
- **BIOS**: `"RSD PTR "` alineado a 16 en el primer KiB de la EBDA (segmento
  en `0x40E`) y en `0xE0000..0xFFFFF`. QEMU/SeaBIOS: `0x000f52e0`, rev 0,
  OEM `BOCHS`, RSDT con 4 entradas.
- **UEFI**: GUID de ACPI 2.0 y, de respaldo, 1.0 en
  `EFI_SYSTEM_TABLE.ConfigurationTable`. QEMU/OVMF (`-m 256`): `0x0f77e014`,
  rev 2, XSDT con 6 entradas. El kernel no barre la ROM por UEFI.
- **Mapeo**: ventana de 32 páginas en `0x3FFC0000`, CR3 `0x1000`, solo
  lectura, NX y sin usuario; vacía después del arranque.
- **Validación**: firma, checksum de 20 bytes y, con rev >= 2, `length >= 36`
  y checksum extendido del RSDP; firma, `36 <= length <= 64 KiB` y suma 0 mod
  256 de la RSDT/XSDT y la MADT; raíz con entradas enteras y no nulas;
  subentradas de la MADT con `length >= 2`, dentro de la tabla y con el
  mínimo de su tipo (8, 12, 10).
- **MADT**: `lapic=0xfee00000`, `PCAT_COMPAT`; CPUs (1 con `-smp 1`, 2 con
  `-smp 2`: `apic_id` 0 y 1, enabled); I/O APIC 0 en `0xfec00000`, GSI base 0;
  5 ISO (IRQ 0 -> GSI 2; 5, 9, 10, 11 con flags `0xd`). Topes 16/4/16, con el
  total y lo guardado por separado.
- **Comandos**: `acpi` y `acpitest` (27 casos de error por el mismo parser).

## Estados y errores (regla `sshhole`)

| `acpi_state` | Causa |
|---|---|
| 0 `unprobed` | todavía no se probó |
| 1 `ok` | RSDP, raíz y MADT válidos |
| 2 `notfound` | sin RSDP (EBDA/ROM por BIOS; el cargador no lo dio por UEFI) |
| 3 `checksum` | suma distinta de 0 (`where`: rsdp, rsdp_ext, rsdt, xsdt, madt) |
| 4 `length` | length fuera de rango o tabla truncada |
| 5 `map` | `acpi_map` falló (`range`, `window` o un `MAP_E_*`) |
| 6 `nomadt` | la raíz no tiene tabla `APIC` |
| 7 `signature` | firma distinta de la esperada |
| 8 `entry` | subentrada de la MADT mal formada (`off`, `type`, `len`) |
| 9 `noroot` | RSDT y XSDT en 0 |
| 10 `nullptr` | entrada nula en la RSDT/XSDT |
| 11 `bootinfo` | sin bootinfo válido |

| Código | Causa |
|---|---|
| `acpi fail 1 args` | `acpi` con palabras de más; no imprime estado |

## `tests/qemu_acpi01_test.sh`

`make qemu-acpi01-test`, también en `make qemu-test`. BIOS `-smp 1`, BIOS
`-smp 2` y UEFI (OVMF) `-smp 2`; sin firmware falla salvo `ACPI01_NO_UEFI=1`.
**10 `ok` en cada arranque (30) y `PASS qemu_acpi01_test (BIOS -smp 1, BIOS
-smp 2 y UEFI -smp 2)`.** Comprueba la línea de arranque, el RSDP (alineado y
en EBDA/ROM por BIOS; igual al que imprimió el cargador por UEFI), la raíz,
la MADT (`lapic` = base de `apic`, `PCAT_COMPAT`), las CPUs, el I/O APIC, los
ISO (IRQ 0 -> GSI 2), `acpi fail 1 args`, los 27 casos de `acpitest` y que
`acpi` no cambia tras el re-parseo.

**Contra la base `25745ba`** (`git archive` en `/tmp/acpi01-base`, compilado
con `build/copihue/copihue` v0.45.47 reutilizado, borrado después) **falla**
con salida 1 (`docs/acpi01-vs-base-25745ba.log`):

```
FAIL: [bios-smp1] el kernel no imprimió la línea 'acpi: ...' al arrancar
```

En `acpi-01` pasa (`docs/acpi01-vs-acpi-01.log`, salida 0).

## Batería

`make qemu-test` (OVMF de Homebrew, UEFI incluido, `/usr/sbin` en el PATH):
**526 `ok`, 13 `PASS:` más `PASS qemu_apic01_test (BIOS y UEFI)` y `PASS
qemu_acpi01_test (...)`, 0 `FAIL`, 0 `SKIP`**, salida 0; 30 `ok` son de
`qemu_acpi01_test.sh`. Las únicas apariciones de «FAIL» están dentro de
líneas `ok` (las `uefi: FAIL step=...` esperadas). Cuenta: `grep -c '^ok'`,
`grep -c 'PASS:'`, `grep -c '^FAIL'`, `grep -c SKIP`.

## Tamaños

| | base `25745ba` | `acpi-01` |
|---|---|---|
| `boot.bin` | 512 B | 512 B |
| `stage2.bin` | 2490 B | 2566 B |
| `kernel.bin` | 1174770 B (2295 sectores) | 1197170 B (2339 sectores) |
| `.bss` | 1182328 B en `0x51f000` | 1186424 B en `0x525000` |
| fin de imagen | `0x63fa78` | `0x646a78` (tope `0x800000`) |
| `loader.bin` (UEFI) | 7368 B | 8506 B |
| `lapageriaos.img` | 4198912 B | 4198912 B |

# FS-06: `fs send -i` y `fs recv` incremental estilo ZFS

Rama `fs-06`, desde `eb7e8c8` (main, PR 101: FS-05; Copihue v0.45.47, sin
cambiar el pin). Sin push ni PR. Sin Python. Detalle en `docs/fs.md` («Send y
recv incremental (FS-06)», «Prueba FS-06»).

## Qué hace

- **`fs send -i <base> <snap> <ruta>`** (`fs_send_i`, `src/kernel/copihue/fs_incr.lap`,
  archivo nuevo importado después de `fs_send.lap`): recorre base y snapshot a
  la vez y arma un árbol de operaciones (`D` directorio parchado, `=` igual,
  `-`, `M`, `+`, `T`), con las entradas en el orden del snapshot. Cabecera de
  60 bytes (flags 2) con nombre, generación y **huella** de la base y su
  CRC32; CRC32 IEEE de punta a punta.
- **Huella**: CRC32 del payload que tendría `fs send <base>` (contenido, orden,
  nombres; no inodos), calculada recorriendo el árbol (`sr_fp`). `fs huella
  <snap>` la imprime. Un snapshot recibido tiene la huella de su origen.
- **`fs recv`** detecta el tipo por los flags y valida todo antes de asignar:
  cabecera, versión, largo, CRC de cabecera (76) y final (64), que la base
  exista (73) y tenga esa huella (74), y cada operación contra la base (75).
  Escribe solo nodos nuevos y directorios parchados sobre una copia COW de la
  base (`=` reusa el inodo) y publica en un solo `fs_commit`; un error a mitad
  de camino llama a `fs_reload`, sin huérfanos.
- `fs send` sin `-i` da los mismos bytes que en FS-05 (`sr_serialize` partido
  en `sr_file`/`sr_tree`, escritura en `sr_out`); `fs reseal` entiende la
  cabecera incremental.

## Códigos nuevos

73 base-inexistente, 74 base-huella, 75 ops-malformadas, 76
stream-crc-cabecera (CRC de la cabecera incremental), 77 base-nombre. Los de
FS-05 (50..72) no cambian; en un flujo entero el CRC de la cabecera sigue
siendo 64.

## `tests/qemu_fs06_test.sh`

`make qemu-fs06-test`, también en `make qemu-test`. **14 `ok`, 0 FAIL.**

- s1 -> s2 con `+` (archivo y directorio), `M`, `-` (archivo y directorio) y
  `T` en los dos sentidos; un archivo de 20 KiB y un directorio sin tocar.
- `fs send -i s1 s2`: 17 registros, **298 bytes** (60 + 234 + 4, contados a
  mano) contra **20777** del flujo entero; huella de la cabecera = `fs huella
  s1`.
- `fs recv` -> s3: **20 bloques** (el scrub sube exactamente 20) contra 73 del
  flujo entero y 42 del archivo de 20 KiB solo; un commit; `fs diff s2 s3` y
  `s3 s2` en 0, `fs diff s1 s3` = `fs diff s1 s2`, huella de s3 = huella de
  s2, scrub limpio.
- Corrupción: cabecera 76, payload y CRC final 64, flags 64; truncado (297,
  63, 0 bytes) 62; con CRC rehechos: ops malas 75, otra huella 74, base
  inexistente 73; `fs rvfault` 72; destino existente 57. Ninguno publica ni
  cambia el scrub.
- Base real borrada 73; otro s1 con otro contenido 74; s3 sigue entero sin su
  base. Códigos de `fs send -i`: 50, 77, 51, 73, 52, 55.
- Dos arranques: s3 sigue (misma raíz y generación), diff 0, misma huella y
  scrub; `fs rollback s3` da el árbol con el orden de s2 y el 20 KiB.

## Batería

- `tests/qemu_fs06_test.sh` contra la imagen de `eb7e8c8` (compilada en
  `/tmp/fs06-base`, borrado después): **falla**, salida 1 (`fs send -i s1
  s2 /tmp/inc.zfs` da `fs send fail 50 argumentos`). En `fs-06`: pasa, 14 `ok`.
- `tests/qemu_fs05_test.sh` sin cambios: 16 `ok`, 0 FAIL.
- `make qemu-test` (BIOS y UEFI con OVMF, PATH con `/usr/sbin:/sbin`): **492
  `ok`, 0 `FAIL`, 0 `SKIP`**, salida 0; 14 de esos `ok` son de
  `qemu_fs06_test.sh`. Las cuatro apariciones de «FAIL» están dentro de
  líneas `ok` (las `uefi: FAIL step=...` esperadas y el «sin FAIL» de la
  prueba de CPU). Corren `qemu_uefi_test`, `qemu_uefi_blk_test`,
  `stage2_big_test` y `qemu_bigkernel_test`.

## Tamaños

`make`, Copihue v0.45.47.

| | `eb7e8c8` | `fs-06` |
|---|---|---|
| `boot.bin` | 512 B | 512 B |
| `stage2.bin` | 2490 B | 2490 B (tope 4096) |
| `kernel.bin` | 1170125 B, 2286 sectores | 1182700 B, 2310 sectores (tope 8192) |
| `.bss` | 1178232 B | 1182328 B (pilas de send/recv incremental) |
| fin de imagen | `0x63da78` | `0x641a78` (tope `0x800000`) |

## Qué queda fuera

- La base sale de la cabecera; no se puede dar a mano. Un incremental se
  aplica solo sobre una base con la huella exacta.
- Un `M` manda el archivo entero, no los bloques cambiados. Sin compresión;
  el flujo sigue limitado a 72 KiB.

# APIC-01: Local APIC (xAPIC) y timer del LAPIC calibrado contra el PIT

Rama `apic-01`, desde `981dad0` (main, PR 99: ZONA-SVC-01). Sin push ni PR.
Pin de Copihue sin cambios (`COPIHUE_COMMIT ?= v0.45.47`). Sin Python: kernel
en Copihue, prueba en bash. Un archivo fuente nuevo,
`src/kernel/copihue/apic.lap` (30 `.lap` en `src/kernel/copihue`), importado
después de `idt.lap`; cambios en `idt.lap`, `kernel.lap` y `shell.lap`.
Detalle en `docs/apic.md`.

## Qué hay

- **Detección**: CPUID hoja 1 EDX bit 9; IA32_APIC_BASE (MSR 0x1B) con bit 11
  (habilitado) y sin bit 10 (x2APIC); base física en los bits 12..51
  (`0xfee00000`, MSR `0xfee00900`, en QEMU por BIOS y por UEFI).
- **Mapeo MMIO**: tablas base (CR3 `0x1000`), `LAPIC_VA = 0x3FFFF000`, flags
  `0x1B | NX`: PWT y PCD, sin bit de usuario. Anillo 3 no la ve; el manejador
  conmuta a CR3 `0x1000` para el EOI si encuentra el PML4 de un proceso.
- **IDT** de 256 entradas (`limit` 4095), 0..47 intactas. 0x40: timer del
  LAPIC (`lapic_ticks`, EOI). 0xFF: espurio (`lapic_spurious`, sin EOI).
- **Habilitado**: SVR `0x1ff`, TPR 0, LINT0 ExtINT y LINT1 NMI (virtual
  wire).
- **Calibración** contra 10 ticks del PIT, divisor 16, LVT enmascarado:
  `init_cnt` ~620000 cuentas por 10 ms en QEMU (nunca 0: si no baja,
  `nocal`). Después, periódico en 0x40 (LVT `0x00020040`).
- **El PIT y el 8259 siguen igual**: planificador, `ticks`, teclado, e1000 y
  disco no cambian de fuente de interrupción.
- **Sin LAPIC**: el kernel sigue con el PIT; `apic: lapic unavailable
  (<causa>)` y `lapic_state` con una causa por valor.
- **Comando `apic`**: estado, base, MSR, APIC ID, versión, max LVT, SVR, LVT
  timer, cuenta actual, `init_cnt`, `cal_elapsed`, `lapic_ticks`, `spurious`,
  `user` (ticks en anillo 3), `cr3sw` y `pit_ticks`. `irqs` agrega
  `lapic_ticks`.

## Estados y errores (regla `sshhole`)

| `lapic_state` | Causa |
|---|---|
| 0 `unprobed` | todavía no se probó |
| 1 `active` | LAPIC habilitado y timer corriendo |
| 2 `nocpu` | CPUID sin hoja 1 o sin EDX bit 9 |
| 3 `disabled` | IA32_APIC_BASE bit 11 en 0 |
| 4 `x2apic` | IA32_APIC_BASE bit 10 en 1 (sin MMIO) |
| 5 `nomap` | `map_in` falló (`apic map=<MAP_E_*>`) |
| 6 `badver` | versión en cero o todo unos |
| 7 `nocal` | la cuenta no bajó al calibrar |

| Código | Causa |
|---|---|
| `apic fail 1 args` | `apic` con palabras de más; no imprime estado |

## `tests/qemu_apic01_test.sh`

`make qemu-apic01-test`, también en `make qemu-test`. BIOS y UEFI (OVMF; sin
firmware falla salvo `APIC01_NO_UEFI=1`). **9 `ok` por BIOS, 9 por UEFI y
`PASS qemu_apic01_test (BIOS y UEFI)`.**

1. Línea de arranque `apic: lapic active base=0xfee00000 id=0 init_cnt=...`.
2. Base = `msr & ~0xfff` = `0xfee00000`; MSR con bit 11 y sin x2APIC.
3. APIC ID 0 (el del arranque), versión 0x14, max LVT 5.
4. SVR `0x000001ff`, LVT timer `0x00020040`.
5. `init_cnt > 0` y `= cal_elapsed / cal_ticks`.
6. `spin 50` entre dos `apic` (batería): `lapic_ticks` +84 con el PIT +82
   (BIOS), +88 con +88 (UEFI); spurious 0.
7. `apic foo` → `apic fail 1 args`; `apic   ` no es argumento.
8. `irqs` con `kbd_lost 0` y `lapic_ticks`; PIT y teclado siguen.
9. `sched` (anillo 3, PML4 propio): `user` = `cr3sw` = 31 (BIOS) y 29
   (UEFI), `sched ok`.

**Contra la base `981dad0`** (worktree en `/tmp/apic01-base`, compilado
con `build/copihue/copihue` v0.45.47 reutilizado, borrado después) **falla**
con salida 1 (`docs/apic01-vs-base-981dad0.log`):

```
FAIL: [bios] el kernel no imprimió la línea 'apic: ...' al arrancar
```

En `apic-01` pasa (`docs/apic01-vs-apic-01.log`, salida 0).

## Batería

`make all && make qemu-test` (OVMF de Homebrew, UEFI incluido, `tcpdump` de
`/usr/sbin` en el PATH): **472 `ok`, 13 `PASS:` más `PASS qemu_apic01_test
(BIOS y UEFI)`, 0 `FAIL`, 0 `SKIP`**, salida 0; 18 `ok` son de
`qemu_apic01_test.sh`. Las únicas apariciones de «FAIL» están dentro de
líneas `ok` (las `uefi: FAIL step=...` esperadas). Cuenta: `grep -c '^ok'`,
`grep -c 'PASS:'`, `grep -c '^FAIL'`, `grep -c SKIP`.

Una corrida anterior con el PATH sin `/usr/sbin` se cortó en
`qemu_zoneip_test` (`FAIL: falta tcpdump`, de entorno; 339 `ok` hasta ahí,
`qemu_apic01_test` todavía no había corrido).

## Tamaños

| | base `981dad0` | `apic-01` |
|---|---|---|
| `boot.bin` | 512 B | 512 B |
| `stage2.bin` | 2490 B | 2490 B |
| `kernel.bin` | 1140676 B (2228 sectores) | 1141225 B (2229 sectores) |
| `.bss` | 1141368 B en `0x517000` | 1145464 B en `0x517000` |
| fin de imagen | `0x62da78` | `0x62ea78` (tope `0x800000`) |
| `lapageriaos.img` | 4198912 B | 4198912 B |

# FS-05: `fs send` y `fs recv` de snapshots con integridad estilo ZFS

Rama `fs-05`, desde `676a757` (main, PR 98: PIN47; Copihue v0.45.47, sin
cambiar el pin). Sin push ni PR. Detalle en `docs/fs.md` («Send y recv
(FS-05)», «Prueba FS-05»).

## Qué hace

- **`fs send <snap> <ruta>`** (`fs_send`, `src/kernel/copihue/fs_send.lap`,
  archivo nuevo importado después de `fs.lap`): recorre el snapshot en
  preorden (pila de 32 niveles, una sola tabla de directorio, cada bloque con
  su CRC), arma el flujo en `fs_big` y lo escribe con `fs_write`: crea o
  reemplaza el archivo en un commit. El snapshot no cambia.
- **`fs recv <ruta> <snap>`** (`fs_recv`): lee el flujo y valida **todo**
  antes de asignar un bloque (cabecera, versión, largo, CRC32 de punta a
  punta, estructura entera, bloques necesarios contra libres); después escribe
  archivos y directorios de abajo hacia arriba en bloques libres y publica el
  snapshot (flag 1 = recibido) en **un solo** `fs_commit`. Un error a mitad de
  camino llama a `fs_reload`: nada se publica, nada queda huérfano.
- **`fs diff`** contra un snapshot recibido compara por contenido (bloque a
  bloque, con CRC) un archivo con otro inodo y el mismo tamaño, porque el
  recibido no comparte inodos con su origen; entre snapshots locales sigue
  por inodo o tamaño (FS-03 no cambia).
- **`fs snap`** sin argumentos lista la tabla (`fs snap list <n> gen=G root=R
  origen=local|recv`, `fs snap list n=N`).
- Herramientas de prueba: `fs poke <ruta> <off> <x>`, `fs trunc <ruta> <n>`,
  `fs reseal <ruta>` (reescriben el archivo con `fs_write`, así la corrupción
  la ve el CRC del flujo y no la lectura del fs) y `fs rvfault <n>` (falla la
  asignación n del próximo recv).

## Formato `LFS5` (versión 1)

Little-endian, sin alinear: cabecera de 40 bytes (magic `LFS5`, versión 1,
flags 0, registros 1..1024, largo del payload, generación y nombre del
origen, CRC32 de los bytes 0..35), registros en preorden (`tipo` 1/2, `largo
del nombre`, nombre, `u32`: tamaño y bytes de un archivo, o cantidad de
entradas de un directorio y sus hijos; la raíz es un directorio sin nombre) y
un CRC32 IEEE (`0xEDB88320`) final de todo lo anterior. Hasta 73728 bytes (un
archivo FS v2) y 32 niveles.

## Códigos (`fs send|recv fail <n> <motivo>`)

50 argumentos, 51 origen-nombre, 52 origen-inexistente, 53 ruta-invalida,
54 ruta-inexistente, 55 ruta-directorio, 56 ruta-por-archivo, 57
destino-existe, 58 destino-reservado (`live`, `del`, `rm`), 59 destino-nombre,
60 stream-magia, 61 stream-version, 62 stream-truncado, 63 stream-malformado,
64 stream-crc, 65 sin-espacio, 66 demasiado-grande, 67 snaps-llena, 68 sin-fs,
69 demasiado-profundo, 70 directorio-lleno, 71 cuota-de-zona, 72
falla-inyectada; 5 crc-bloque, 8 fs-roto, 1..4 disco; el 12 sale como `fs old
version`. Orden de `recv`: magia; CRC de la cabecera; versión; largo (62 si
falta, 63 si sobra); CRC de punta a punta; estructura. Así un byte cambiado en
la cabecera (salvo la magia), el payload o el CRC da 64.

## `tests/qemu_fs05_test.sh`

`make qemu-fs05-test`, también en `make qemu-test`. **16 `ok`, 0 FAIL.**

1. `fs send s1`: 12 nodos, 20692 bytes (40 + 20648 + 4, contados a mano), un
   commit.
2. `fs recv s2`: 61 bloques (el scrub sube 61), un commit, raíz distinta,
   `fs diff s1 s2` y `s2 s1` sin cambios, cada archivo leído de s2.
3. Control: mismo tamaño y otro texto sale como `M`; reenvío de s2.
4. Cabecera (nombre, cuenta de registros): 64; deshecho, se recibe.
5. Payload (registro, datos de 20 KiB) y CRC final: 64.
6. Magia 60; versión 64 sin rehacer el CRC y 61 con `fs reseal`.
7. Truncado (1 byte menos, 30 bytes, vacío): 62.
8. CRC buenos y estructura mala (raíz, `/` en un nombre, cuenta, flags): 63.
9. Ninguno publicó: s1 y s2 intactos, sin huérfanos.
10. 50 a 59 sin publicar.
11. Falla inyectada (72) en la asignación 30 de 61: sin commit ni huérfanos;
    el recv siguiente entra.
12. Disco lleno con archivos de 72 y 1 KiB (`libres=5`).
13. (C) 66 (archivo de 72 KiB en el snapshot), 67 (8 snapshots), 65 en recv y
    send con el disco lleno: sin publicar, sin huérfanos.
14. (D) segundo arranque: s2 sigue (misma raíz y generación), diff 0, scrub
    igual (261); `fs rollback s2` da el árbol exacto (orden, vacíos, 20 KiB
    con su patrón).
15. (E) disco sin formato: 68 en send y recv.
16. Cierre.

## Batería

- `make clean && make` con Copihue v0.45.47 (clonado de nuevo): sin errores.
- `make qemu-fs05-test`: **16 `ok`, 0 FAIL** (2 min 31 s).
- `make qemu-test` (BIOS y UEFI con OVMF): **460 `ok`, 0 `FAIL`, 0 `SKIP`**,
  salida 0; 16 de esos `ok` son de `qemu_fs05_test.sh`. Hay cuatro «FAIL» y
  están dentro de líneas `ok`: las `uefi: FAIL step=...` esperadas y el «sin
  FAIL» de la prueba de CPU. Corren `qemu_uefi_test`, `qemu_uefi_blk_test`,
  `stage2_big_test` y `qemu_bigkernel_test`.
- Dos corridas anteriores no quedaron limpias por el entorno, no por FS-05. En
  la primera, `qemu_smf01_test.sh` falló una vez en `zone stat g`: la línea
  esperada apareció en la salida justo después de la comprobación (carrera de
  tiempos de la prueba). Corrida sola pasó 3 de 3 veces y pasó en las dos
  baterías siguientes. En la segunda, `qemu_zoneip_test.sh` dio «falta
  tcpdump» porque el PATH del shell no tenía `/usr/sbin`; la tercera corrió con
  `/usr/sbin:/sbin` agregados.

## Tamaños

`make`, Copihue v0.45.47.

| | `676a757` | `fs-05` |
|---|---|---|
| `stage2.bin` | 2490 B | 2490 B (tope 4096) |
| `kernel.bin` | 1132033 B | 1149194 B, 2245 sectores (tope 8192) |
| `.bss` | 1140584 B | 1177448 B (`sr_e` 32 KiB, pilas y tablas) |
| fin de imagen | `0x62b768` | `0x638768` (tope `0x800000`) |

## Qué queda fuera

- `fs send` no es incremental ni comprime; el flujo vive en un archivo del
  mismo fs, así que un snapshot cuyo flujo pasa de 72 KiB da 66. Un clon
  compartido se recibe duplicado.
- `fs recv` no recibe sobre un snapshot que existe ni reemplaza el árbol vivo
  (para eso, `fs rollback`).
- `fs diff` compara por contenido solo cuando uno de los dos lados es un
  snapshot recibido.

# ZONA-SVC-01: manifiestos multiprograma por zona

Rama `zona-svc-01`, desde `ac40323` (main, PR 95: SMF-01). Sin push ni PR.
Pin de Copihue sin cambios (`COPIHUE_COMMIT ?= v0.45.44`). Sin Python: kernel
en Copihue, prueba en bash. Ningún archivo fuente nuevo (29 `.lap` en
`src/kernel/copihue`, como en la base), ningún `import`, `*_img.lap` ni
programa de usuario nuevo. El código va en `zman.lap`, `zone.lap`,
`zpersist.lap` y `shell.lap`. Detalle en `docs/zonas.md` («Varios servicios
por zona (ZONA-SVC-01)»).

## Qué hay

- **Hasta 4 servicios por zona** (`ZONE_MAX_SVC`): el 0 es el `program=` de
  siempre (`zone_prog`); los extra en `zone_sx`, el total en `zone_nsvc` y los
  pids del último arranque en `zone_spid`.
- **Declaración**: `service=<prog>` repetible en el manifiesto de `zone
  create`; `zone svc add|del|list <zona> [prog]` en el shell. Cada nombre con
  las reglas de `program=`.
- **Arranque** (`zm_svc_build`): primer plano, `bg`, `autoboot`, syscall 32 y
  reinicio de SMF-01 lanzan todos los servicios en la misma zona, con sus
  cuotas e IP. Si uno no se arma, se retiran los demás (sin fugas) y la zona
  queda como estaba.
- **Fin, alto y reinicio**: la zona sigue `running` mientras tenga procesos;
  `zone halt` retira todos; el reinicio de SMF-01 relanza todos.
- **Observabilidad**: `zone svc list` (pid y `running`/`stopped` de cada
  uno), `zone stat ... svcs=<n> vivos=<m>` y `zone show` con `service=`, solo
  con más de un servicio.
- **Persistencia**: `service=` al final de `/etc/zonas/<n>`, dentro del CRC,
  solo con más de un servicio; lectura estricta en `zp_parse`.

## Errores (regla `sshhole`)

| Código | Causa |
|---|---|
| 30 `zona-inexistente` | sin nombre o la zona no existe |
| 50 `zona-sin-manifiesto` | zona de `zone create <nombre> <páginas>` |
| 47 `programa-invalido` | nombre de programa vacío, largo, con `/` u otro byte |
| 90 `servicios-de-la-global` | `zone svc` sobre la global |
| 91 `servicios-en-marcha` | `add`/`del` con la zona running o con procesos |
| 92 `servicios-llenos` | un quinto programa |
| 93 `servicio-duplicado` | el programa ya es servicio (o se repite en el manifiesto) |
| 94 `servicio-inexistente` | `del` de un programa que no es servicio |
| 95 `servicio-unico` | `del` del único servicio |
| 96 `servicios-sobre-procs` | al arrancar, más servicios que `procs=` (-96 en la syscall 32) |
| 97 `svc-subcomando-invalido` | subcomando desconocido o palabras de más |

## `tests/qemu_zonasvc01_test.sh`

`make qemu-zonasvc01-test`, también en `make qemu-test`. **10 `ok` y
`PASS: qemu_zonasvc01_test`.**

1. (f) u (un programa): `zone svc list`, `zone boot`, `zone stat`, `zone show`
   y `/etc/zonas/u` byte a byte como antes (104 bytes, CRC calculado en el
   anfitrión).
2. (m) `zone create` con `service=`: 93, 47, 92; m = gasta + gastb.
3. (a) `zone svc add/list/del`.
4. (b) 30, 90, 50, 93, 92, 94, 95, 47, 97.
5. (c) m en segundo plano: gasta y gastb a la vez (`ps` pid=1 y pid=2 en la
   zona de m, `zone svc list` running, `zone stat` `proc=2 svcs=2 vivos=2`,
   `zone ls` `proc=2/3`); `add`/`del` en marcha 91.
6. (e) `zone halt m`: `zone bg end m estado=halted pag=0`, `zone bg fin` sin
   fuga, `fork free` igual antes y después, sin procesos de m.
7. (q) `cputot=40` retira a los dos servicios de c; `procs=1` 96; segundo
   programa inexistente 51; `mem=` para uno solo 55: sin procesos ni marcos.
8. (s) r (hola + zpget) en primer plano; f2 (falla + fallb, on-failure 1) se
   reinicia una vez relanzando los dos y queda en `maintenance`.
9. (d) `zone save m` con `service=gastb` byte a byte; a mano 93, 92, 47, 73.
10. (g) Segundo arranque de QEMU: m vuelve sola (autoboot) con sus dos
    servicios; u igual; sg (a mano) corre sus dos servicios; `zone halt m` sin
    fuga.

**Contra la base `ac40323`** (worktree en `/tmp/zonasvc01-base`, compilado
con el mismo Copihue v0.45.44, borrado después) **falla** con salida 1:

```
FAIL: 'zone svc list u' debía dar 'zone svc u 0 hola pid=- estado=stopped': zone fail 11|
```

## Batería

`make all && make qemu-test` (OVMF de Homebrew, UEFI incluido): **446 `ok`,
13 `PASS:`, 0 `FAIL`, 0 `SKIP`**, salida 0; 10 `ok` y el `PASS:` son de
`qemu_zonasvc01_test.sh`. Las únicas apariciones de «FAIL» están dentro de
líneas `ok` (las `uefi: FAIL step=...` esperadas y «sin FAIL»). Cuenta:
`grep -c '^ok'`, `grep -c 'PASS:'`, `grep -c '^FAIL'`, `grep -c SKIP`.
`scripts/chksizes.sh` (pag2, atk2) y `tests/stage2_big_test.sh` pasan.

La corrida anterior se cortó en `qemu_shellpreempt_test` (b) (`fs cat
/s/k2 durante (b)`, con el host cargado, load ~10-12), la misma falla de
temporización que ya aparecía en la base de SMF-01. Sola pasó 3 de 3 (9
`ok` cada vez) y la batería completa, repetida sobre los commits, pasó.

## Tamaños

| | base `ac40323` | `zona-svc-01` |
|---|---|---|
| `boot.bin` | 512 B | 512 B |
| `stage2.bin` | 2521 B | 2521 B |
| `kernel.bin` | 1033505 B (2019 sectores) | 1038052 B (2028 sectores) |
| `.bss` | 1140456 B en `0x4fd000` | 1141240 B en `0x4fe000` |
| fin de imagen | `0x6136e8` | `0x6149f8` (tope `0x800000`) |

# HTTP-03: httpd concurrente con accept() + fork()

Rama `http-03`, desde `8707278` (main, PR 97: RED-05). Sin push ni PR. Pin de
Copihue sin cambios (v0.45.44). Detalle en `docs/red.md`, «HTTP-03: httpd
concurrente con `accept()` + `fork()`».

## Paso 0: cómo estaba en `8707278`

- **httpd** (`src/user/httpd.lap`): un solo proceso, `accept(lfd, 6000)` y
  `serve(c)` en línea; una conexión a la vez. Un cliente que no termina la
  petición retiene al servidor hasta 5 s por cada `recv` (`RTMO`), y las demás
  conexiones esperan en la cola del escuchador.
- **fork** (29, `fork.lap`): COW-01; RED-05: el hijo hereda los fd UDP y TCP
  con +1 referencia; tope `SOCK_REFMAX` = 6 por socket (-45 y reversión).
  Errores -40 sin memoria, -41 tabla llena (`NPROC` = 8), -42 cuota de
  páginas, -43 tope de procesos de la zona, -45 tope de referencias.
- **wait** (31): `wait(pid, flags)` → `(pid, código)`; `flags & 1` no bloquea
  (-61 `WAIT_E_ALIVE` con hijos vivos, -60 `WAIT_E_NOCHILD` sin hijos). Un
  hijo que sale deja sus páginas en `exit` (`release_proc`) y queda zombi
  (solo la ranura) hasta que el padre lo recoge.
- **TCP** (`tcp.lap`): 8 TCB en total, 4 fd por proceso; `close` (22) quita una
  referencia y solo la última cierra de verdad (FIN o RST).
- **Zonas** (`zone.lap`, `zman.lap`): `zone create` no da la 29 ni la 31
  (`zone fork` las agrega); un manifiesto puede pedirlas (`zm_sys_allowed`).
  Todas las pruebas viejas con httpd en una zona usan manifiestos sin `29,31`.
- **Salida de anillo 3** (`usermode.lap`, `uline_putc`): por líneas, por
  proceso, sin mezclarse.
- **`net socks`** en un arranque limpio daba `tcp ... bad=8`: `tc_own` de la
  `.bss` en 0 hasta el primer `tcp_reset`.

## Qué se hizo

1. **accept() + fork()** en `httpd.lap`: tras `accept`, `fork`; el hijo cierra
   el escuchador heredado, atiende la petición con el mismo `serve`, cierra la
   conexión y sale con 0 (contestó) o 1 (sin petición); el padre cierra su
   referencia y vuelve a `accept`.
2. **Cosecha sin bloquear**: `yield` + `wait(-1, 1)` antes de cada fork con
   hijos vivos; `accept` con plazos de 100 ticks mientras haya hijos; al
   salir, `wait(-1, 0)` hasta que no quede ninguno.
3. **Tope de 4 hijos vivos**, bajo `SOCK_REFMAX` (1 + 4 = 5 referencias al
   escuchador), `NPROC` (1 + 4 ranuras) y los 8 TCB (escuchador + 4 + la que
   entra = 6). En el tope, `wait` bloqueante a un hijo antes de aceptar otra.
4. **Degradación en línea** si fork falla (`httpd fork <código> en linea`); sin
   la 31 nunca hace fork (`httpd modo en-linea wait=-1`, el mismo
   `accept(lfd, 6000)` de antes).
5. **Cuenta de peticiones** por el código de salida de cada hijo recogido:
   `peticiones` de `/estado` y `httpd fin peticiones=N` siguen dando las
   respuestas que vio el cliente.
6. **Arranque**: `kmain` llama a `tcp_reset()` (`net socks bad=0` desde el
   arranque).
7. **Prueba**: `tests/qemu_http03_test.sh` (`make qemu-http03-test`, en `make
   qemu-test`).

## Decisiones

- **Sin cambios en el kernel para cosechar**: `wait(-1, 1)` ya es la cosecha
  no bloqueante limpia (un código por hecho: -61 vivos, -60 sin hijos, -1 la
  zona lo niega). Lo único que se tocó es `tcp_reset` en el arranque.
- **Código de salida del hijo**: 0 contestó, 1 sin petición (el par cerró o
  venció el plazo). Un muerto por excepción es 256 + vector (fork.lap): tres
  hechos, tres valores. El padre no puede ver lo que el hijo contó (COW), así
  que la cuenta viaja en el código.
- **`yield` antes de recoger**: el hijo cierra la conexión y después sale; sin
  ceder, el padre podía aceptar la siguiente conexión del mismo cliente antes
  de que el hijo terminara de salir, y `peticiones` de `/estado` quedaba una
  atrás (`qemu_http_test` (c) exige el número exacto). Con un `yield`, el hijo
  listo termina primero.
- **Tope 4**, no 5: con 5 el escuchador llegaría a 6 referencias, justo
  `SOCK_REFMAX`; con 4 queda una de margen y 2 TCB libres para TIME_WAIT.
- **Modo en línea en zonas sin la 31**: un hijo que no se puede recoger queda
  zombi para siempre; mejor no crearlo. Así las pruebas viejas (zonas con
  manifiestos sin `29,31`) ven exactamente el httpd de antes, salvo una línea
  `httpd modo en-linea wait=-1` y una negación más en `niega`.
- **Prueba en dos sitios**: con `exec httpd` el shell no responde hasta que
  httpd sale, así que «después de la ráfaga» se mira desde el propio servidor
  (`/estado`: memoria libre igual que antes) y al salir (`ps`, `net socks`,
  `fork cow`, `lock`); y con httpd en una zona en segundo plano con
  `syscalls=...,29,31` el shell mira `ps` y `net socks` mientras httpd sigue
  vivo.
- **`exec fwait` antes de medir F0**: el primer proceso del arranque toma para
  siempre 2 marcos (la PDPT y la PD compartidas de la mitad del kernel,
  `shared_init`); medido sin eso, `fork cow free` bajaba 2 tras la primera
  corrida y nunca más (se comprobó con tres `exec httpd` seguidos: 31430,
  31430, 31430).

## Tamaños

Copihue v0.45.44, `make all`.

| | `8707278` | HTTP-03 |
|---|---|---|
| `stage2.bin` | 2521 B | 2521 B (tope 4096) |
| `kernel.bin` | 1132033 B, 2212 sectores | 1144321 B, 2236 sectores (tope 8192) |
| `.bss` | 1140584 B en `0x515000` | 1140584 B en `0x518000` |
| fin de imagen | `0x62b768` | `0x62e768` (tope `0x800000`) |
| `httpd.axe` | 18144 B: texto 14403 (4 páginas), datos 1728, bss 8816, 7 páginas | 22452 B: texto 16455 (5 páginas), datos 1940, bss 8888, 8 páginas |

Lo que crece el kernel (+12288 B) es la imagen de httpd en `user_imgs.lap`
(`mkaxe.sh`, 4490 escrituras) y la llamada a `tcp_reset`.

## Verificación contra la base

`tests/qemu_http03_test.sh` contra la imagen de `8707278` compilada en un
worktree temporal (`/tmp/http03-base`, con el mismo `build/copihue/copihue`,
borrado después): **falla**, salida 1, en (a): `FAIL: GET /: curl no terminó
en 2 s (rc=28)`; el segundo cliente queda detrás del cliente lento (log:
`docs/http03-vs-base-8707278.log`). En `http-03`: **pasa**, 8 `ok`
(`docs/http03-vs-http-03.log`).

## Batería

`make qemu-test` completo (BIOS y UEFI, con OVMF
`/opt/homebrew/share/qemu/edk2-x86_64-code.fd`): **452 `ok`, 0 `FAIL`, 0
`SKIP`**, salida 0 (`MAKE_EXIT=0`). Las 4 apariciones de «FAIL» están dentro
de líneas `ok` (las que la prueba de UEFI espera a propósito y «sin FAIL» de
`qemu_cpu_test`). `qemu_http_test`, `qemu_http02_test`, `qemu_sched_test`,
`qemu_zoneip_test`, `qemu_red04_test`, `qemu_shellpreempt_test`,
`qemu_red05_test` (todas las que corren httpd) y las demás pasan sin cambios;
la nueva, 8 `ok` en `qemu_http03_test`.

## Fuera de alcance

- Un hijo en una zona con cuota de páginas justa puede morir en una copia COW
  (la cuota se agota después de fork): el kernel lo da de baja, cierra su
  conexión (el cliente ve el cierre sin respuesta) y el padre lo recoge con
  `httpd hijo pid=P muerto code=270` y sigue; no queda nada tomado. Ninguna
  prueba lo ejercita.
- Sin keep-alive ni HTTP/1.1 persistente: una petición por conexión, como
  antes.

# PIN47: pin de Copihue v0.45.44 → v0.45.47

Rama `pin-v0.45.47`, desde `origin/main` `5237a0a` (PR 94, ZONA-NET-01). Sin
push ni PR.

## Pin verificado

- Base: `COPIHUE_COMMIT ?= v0.45.44`; `git -C build/copihue rev-parse HEAD` =
  `676307499c3db5d97347c2c25448efca2934e490`.
- Nuevo: `COPIHUE_COMMIT ?= v0.45.47`, `build/copihue` borrado y reconstruido
  por `make all`; `git -C build/copihue rev-parse HEAD` =
  `2fe96b56e598cf22156ccd65b377dfa706eb23ad`.
- `.github/workflows/ci.yml` no tiene pin: no se tocó.

## Línea base (`5237a0a`, v0.45.44)

`make all`, `make uefi-image` y `make qemu-test` completo antes de tocar
nada. Log y copias de `boot.bin`, `stage2.bin`, `kernel.bin`, `kernel.asm`,
`lapageriaos.img`, `loader.bin`/`loader.asm`/`BOOTX64.EFI`, todos los `.axe`,
`.sizes`, `.bin` de usuario y `user_imgs.lap` en `../pin47-base/build/`
(`qemu-test-base.log` en `../pin47-base/`).

## Qué cambió cada versión en este árbol

El árbol compila con v0.45.47 sin ningún error ni cambio de código. Ninguna
regla nueva rechazó nada.

- **v0.45.45** (hallazgos 167 a 173). En bits 16/32 `cpuid()`, `inl()`,
  `rdmsr()` y `read_cr0()`..`read_cr4()` son `u32` (168). Los literales que
  ningún registro de 32 bits tiene (167), el `i64` que toma un `u32` (169) y la
  escritura angosta del acumulador (170) no aparecen en `boot.lap` ni en
  `stage2.lap`. Ver la decisión del cast abajo.
- **v0.45.46** (174 a 176). En bits 16/32 una operación de literales es el
  literal de su valor: `stage2.lap:278`, `cpuid_edx(0x80000001) & (1 << 29)`,
  pasa de calcular `1 << 29` en ejecución (`push`/`mov`/`shl`/`pop`) a
  `mov eax, 536870912`. Mismo valor, 31 bytes menos. En 64 bits `rdmsr()` es
  `u64` (176): los dos usos del kernel (`nx.lap:50` `(rdmsr(..) & bit) == 0`,
  `nx.lap:239` y `usermode.lap:246-247` `rdmsr(..) | bit` a `wrmsr`) son bits de
  EFER: mismo código.
- **v0.45.47** (177 a 180). Sin tope de 64 archivos ni de nombres
  `mod__item`: el kernel son 29 archivos (`kernel.lap` + 28 `import`) y
  `user_imgs.lap` sigue agrupado en un solo archivo, sin cambios. En 64 bits
  `read_cr0()`..`read_cr4()` son `u64` (179). Revisados todos los sitios:
  - `paging.lap:81` `cr3_root`: `(read_cr3() >> 12) << 12` pasa de `sar` a
    `shr` (1 byte de `kernel.bin`, offset 16896, `0xF8` → `0xE8`). CR3 no tiene
    bits altos al leerlo (sin PCID; el bit 63 de no-flush solo existe al
    escribir), así que el valor es el mismo; `shr` es además lo correcto para
    una dirección física.
  - `read_cr2()` en `hh.lap:23,32`, `idt.lap:133,239,245,248,281`,
    `nx.lap:287,297`, `sched.lap:660`, `vm.lap:27`: se guarda en globales o
    parámetros `i64` (`hh_last_cr2`, `nx_last_cr2`, `vm_cr2`, `fault_addr`,
    `cow_fault`, `user_kill`, `trace_hit`, `demand_map`) y se compara con
    `==`/`!=` o se imprime: mismo código. En 64 bits un `u64` pasa a un `i64`
    sin cast (169 es solo de bits 16/32).
  - `read_cr3()` en `hh.lap:121`, `net.lap:469` (`old != 0x1000`),
    `nx.lap:205,226,254`, `sched.lap:729,735,1323`, `shell.lap:795`,
    `usermode.lap:354`: se guarda, se compara por igualdad, se imprime o vuelve
    a `write_cr3`: mismo código.
  - `read_cr0()` en `nx.lap:57,253`: `&`/`|` con el bit WP: mismo código.
  - No hizo falta ajustar ningún tipo ni cast: el `-S` del kernel solo difiere
    en esa línea y en la cabecera.

## Decisión sobre el cast de stage2

`stage2.lap:277` era `if ((cpuid(0x80000000) as u32) < 0x80000001)` (PIN44,
por el hallazgo 159). Desde v0.45.45 `cpuid()` ya es `u32` en bits 16/32, así
que se probó `if (cpuid(0x80000000) < 0x80000001)`: compila y `stage2.bin` sale
**idéntico byte a byte** (`cmp`) al de v0.45.47 con el cast (`cmp eax, ebx` +
`jae`). Se quitó: más corto, igual de claro y sin cambio de binario. El
comentario de encima dice ahora por qué no hace falta el cast.

## Comparación de binarios (base v0.45.44 → v0.45.47)

| archivo | resultado |
|---|---|
| `boot.bin` | idéntico (y `boot -S` igual salvo la cabecera) |
| `stage2.bin` | 2521 → 2490 B: solo `1 << 29` plegado (174); el `-S` difiere solo en esas líneas y la cabecera |
| `kernel.bin` | 1015723 B, 1 byte distinto (`sar` → `shr` en `cr3_root`, 179) |
| `kernel.asm` | cabecera `; Generated by Copihue` y esa instrucción |
| `lapageriaos.img` | distinto solo por `stage2.bin` y ese byte del kernel |
| `loader.bin`, `BOOTX64.EFI`, `loader.asm` | idénticos |
| todos los `.axe`, `.sizes`, `.bin` de usuario, `user_imgs.lap` | idénticos |

## Pruebas

| | base (v0.45.44) | PIN47 (v0.45.47) |
|---|---|---|
| `make qemu-test` (BIOS + UEFI) | 418 `ok`, 11 `PASS:`, 0 `FAIL`, 0 `SKIP`, salida 0 | 418 `ok`, 11 `PASS:`, 0 `FAIL`, 0 `SKIP`, salida 0 |
| `make copihue-gaps-test` | 3 `ok`, salida 0 | 3 `ok`, salida 0 |
| `scripts/chksizes.sh` (24 llamadas dentro de `make all`) | pasa | pasa |
| `make uefi-pe-test` (dentro de `qemu-test`) | ok | ok |

Las líneas `ok` de las dos corridas solo difieren en números que dependen del
tiempo (ticks, `round-robin timer=`, ISN de TCP, cuántos cambios mide el
`global/zb`). Las apariciones de «FAIL» dentro de líneas `ok` son las que la
prueba de UEFI espera a propósito. `qemu-test` corrió sobre el árbol final
(con el cast quitado); después solo se cambió documentación.

## Tamaños

| | base | PIN47 |
|---|---|---|
| `boot.bin` | 512 B | 512 B |
| `stage2.bin` | 2521 B | 2490 B (tope 4096) |
| `kernel.bin` | 1015723 B, 1984 sectores | 1015723 B, 1984 sectores (tope 8192) |
| `.bss` | 1137345 B | 1137345 B |
| fin de imagen | `0x60da6c` | `0x60da6c` (tope `0x800000`) |
| cargador UEFI | 7368 B (`BOOTX64.EFI` 8704 B) | 7368 B (8704 B) |

## Archivos cambiados

`Makefile` (pin), `src/bootloader/stage2.lap` (sin el cast y comentario),
`README.md`, `CHANGELOG.md` (entrada PIN47 arriba), `docs/PEDIDOS_COPIHUE.md`,
`RESUMEN.md`. Los logs históricos de `docs/` que mencionan v0.45.44 no se
tocaron.

## Pedidos a Copihue

Ninguno. No apareció ningún bug ni hizo falta ninguna característica.

## Sin probar

- El CI de GitHub no se corrió (sin push).
- Una CPU con PCID activo (CR3 con bits bajos de PCID): ni QEMU aquí ni el
  kernel lo usan; `cr3_root` igual los borra con `<< 12`.

# RED-05: sockets heredados en fork() con conteo de referencias

Rama `red-05`, desde `5237a0a` (main, PR 94: ZONA-NET-01). Sin push ni PR. Pin
de Copihue sin cambios (v0.45.44). Detalle en `docs/red.md`, «Sockets
heredados en fork (RED-05)».

## Paso 0: cómo estaba en `5237a0a`

- **fork** (`fork.lap`, `sys_fork`): el hijo copiaba páginas (COW), zona y
  regiones, pero llamaba a `udp_release(ci)` y `tcp_release(ci)` y nacía **sin
  sockets** («No hereda sockets»). `exec` (30) no tocaba los fd.
- **Muerte** (`sched.lap`, `release_proc`): exit, fallo de anillo 3
  (`user_kill_now` → `exit_current`, `doom_reap`), `proc_kill` (26), `zone
  halt` y el tope de CPU terminan en `release_proc`, que cierra los fd UDP y TCP
  del proceso.
- **UDP** (`udp.lap`): 8 sockets, `udp_fdmap[(NPROC + 2) * 4]` (fd → socket +
  1) por dueño, un solo dueño por socket (`udp_owner`). `close` soltaba el
  puerto y la cola; `udp_rx` despertaba solo a `udp_owner`.
- **TCP** (`tcp.lap`): 8 TCB, `tcp_fdmap` igual, `tc_own` (dueño o -1 si
  huérfano). `close` mandaba FIN (o RST con datos sin leer, o liberaba el
  escuchador con RST a sus hijos); `tcp_event` despertaba solo a `tc_own`.
- **Zonas** (`net.lap`, ZONA-NET-01): `net_sock_zone_ok(dueño, ip)` en la
  entrega (con el único dueño) y en `send`; recv y accept no lo miraban.
- **Candados** (`lock.lap`): 12..22 con `LK_NET`; fork (29) con `LK_ZONE |
  LK_CON`.

## Qué se hizo

1. **Referencias** `udp_ref[8]` y `tc_ref[8]`: número de entradas de fd que
   apuntan al socket. `bind`/`listen`/`accept`/`connect` dejan 1
   (`tcp_attach`).
2. **fork** (`udp_fork_dup`, `tcp_fork_dup`, llamadas desde `sys_fork` después
   de `proc_tables` y antes de `fork_space`): cada fd del padre pasa al hijo con
   el mismo número, +1 referencia. Un connect a medias no se hereda.
3. **close / muerte**: quitan solo la referencia de ese fd; el cierre de verdad
   (puerto y cola; FIN, RST, escuchador y su cola) solo con la última. El dueño
   (`udp_owner`, `tc_own`) pasa a otro si era el que cerró.
4. **Tope** `SOCK_REFMAX` = 6: fork da **-45** `FORK_E_SOCK` (nuevo; los
   -40..-44 no cambian) y deshace lo sumado; si falla algo después,
   `release_proc` del hijo suelta sus referencias.
5. **Despertar** a todos los dueños dormidos del socket (UDP y TCP).
6. **Zonas**: la entrega exige que todos los dueños sean de la zona de la IP
   del socket (`udp_zone_ok`, `tcp_zone_ok`); `recv` (14, 21) y `accept` (18)
   dan -99 desde otra zona, como `send`. El hijo hereda la zona del padre.
7. **Candado**: fork toma también `LK_NET`.
8. **Observabilidad**: `net socks` (`used/held refs fds orphan bad max dup unref
   forkfail`); `net plant`. Pruebas sin dispositivo en `udp test` (110..127) y
   `tcp test` (210..230, `tcp test ref ok`).
9. **Prueba**: `src/user/rsrv.lap`, `rudp.lap`, `rciclo.lap`, `rzona.lap`,
   `rsalta.lap` y `tests/qemu_red05_test.sh` (`make qemu-red05-test`, en `make
   qemu-test`).

## Decisiones

- Las tablas de fd por proceso ya existían (4 UDP + 4 TCP por ranura): se
  reusan, con el mismo número de fd en el hijo. La cuenta vive en el socket y
  `net socks` comprueba que siempre sea igual al número de fd que lo apuntan
  (`bad=0`).
- Con varios dueños, la entrega se niega si **cualquiera** está en otra zona:
  así un dato que va a la IP de una zona nunca queda en una cola que se pueda
  leer desde otra. Es más estricto que «basta uno»; con un solo dueño es lo
  mismo que ZONA-NET-01.
- El tope es por socket y fijo (6, con 8 ranuras): el hijo recibe una tabla de
  fd nueva del mismo tamaño que la del padre, así que esa tabla no se agota en
  fork; el tope da un fallo concreto, con su código, que la prueba ejercita con
  la reversión parcial.
- -45 es nuevo y no se usaba (los de fork son -40..-44, exec -50..-58, wait
  -60..-65).
- `exec` conserva los fd (sin `close-on-exec`), como antes.

## Tamaños

Copihue v0.45.44, `make all`.

| | `5237a0a` | RED-05 |
|---|---|---|
| `stage2.bin` | 2521 B | 2521 B (tope 4096) |
| `kernel.bin` | 1015723 B, 1984 sectores | 1118347 B, 2185 sectores (tope 8192) |
| `.bss` | 1137345 B | 1137473 B (+128: `udp_ref` y `tc_ref`) |
| fin de imagen | `0x60da6c` | `0x626bcc` (tope `0x800000`) |
| `lapageriaos.img` | 4198912 B | 4198912 B |
| programas (AXE2) | — | `rsrv` 4316 B, `rudp` 4353, `rciclo` 4341, `rzona` 4292, `rsalta` 4265 (texto 4096, 2 páginas cada uno) |

Casi todo lo que crece el kernel son las cinco imágenes nuevas en
`user_imgs.lap` (`mkaxe.sh` escribe de a 4 bytes: 639 a 836 escrituras por
programa).

## Verificación contra la base

`tests/qemu_red05_test.sh` contra la imagen de `5237a0a` compilada en un
worktree temporal (`/tmp/red05-base-check`, borrado después): **falla**, salida
1 (`net plant` y `net socks` dan `net fail arg`, `tcp test` sin `ref ok`, `exec
rsrv` da `exec fail 7`). Log: `docs/red05-vs-base-5237a0a.log`. Aparte, con los
programas plantados por la imagen de RED-05 en el mismo disco y la base
arrancada encima, falla por comportamiento (99 comprobaciones): los hijos
reciben -9 en todo fd heredado, el `close` del padre corta la conexión (los
clientes no reciben nada) y el fork del tope sale bien (`forklim=46`; log:
`docs/red05-base-comportamiento.log`). En `red-05`: **pasa**,
7 `ok` y `ok   qemu_red05_test` (`docs/red05-vs-red-05.log`).

## Batería

`make qemu-test` completo (BIOS y UEFI, con OVMF): **426 `ok`, 0 `FAIL`, 0 `SKIP`**,
salida 0 (`MAKE_EXIT=0`). Las 4 apariciones de «FAIL» están dentro de líneas `ok`
(las que la prueba de UEFI espera a propósito). `qemu_red04_test`,
`qemu_zonanet01_test`, `qemu_fork_test`, `qemu_cow_test`, `qemu_tcp_test`,
`qemu_udp_test` y las demás pasan sin cambios; la nueva,
`ok   qemu_red05_test` (`docs/red05-vs-red-05.log`).

## Fuera de alcance, visto en la prueba

La syscall 9 (cambio de zona desde la global) no pasa la cuenta de procesos de
la global a la zona; al terminar, `release_proc` descuenta en la zona nueva y
la global queda con uno de más hasta el próximo arranque. Es el comportamiento
documentado de la 9 («no toca el tope»); no se cambió. `rsalta` es lo último
que corre en su arranque.

## Pedidos a Copihue

Ninguno: v0.45.44 compiló todo sin cambios; `docs/PEDIDOS_COPIHUE.md` sin
cambios.

# SMF-01: supervisión y reinicio automático de zonas (estilo Solaris SMF)

Rama `smf-01`, empezada desde `a2e7f80` (main, PR 92: FS-04). Sin push ni PR.
Pin de Copihue sin cambios (`COPIHUE_COMMIT ?= v0.45.44`). Sin Python: kernel
en Copihue, prueba en bash. `kernel.lap` sigue con **62 `import`** (63
archivos fuente, tope 64): ningún `import` ni `*_img.lap` nuevo, ningún
programa de usuario nuevo. El código va en `zman.lap`, `zone.lap`,
`zpersist.lap`, `sched.lap`, `keyboard.lap` y `shell.lap`. Detalle en
`docs/zonas.md` («Supervisión y reinicio (SMF-01)»).

## Qué hay

- **Estado `maintenance`** (`ZS_MAINT` = 6), por `zm_set_st`: cada cambio deja
  `zone-state` (sonda 20). `zm_state_name` lo nombra `maintenance` (el nombre
  de `svcs`).
- **Campos por zona** (`zone.lap`): `zone_rpol` (0 never por defecto, 1
  on-failure, 2 always), `zone_rmax` (max_restarts, 0..64, 3 por defecto),
  `zone_rcnt` (reinicios automáticos seguidos), `zone_lastx` (last_exit, -1 si
  nunca corrió), `zone_hreq` (la detuvo `zone halt`) y `zone_rpend` (reinicio
  pendiente).
- **last_exit**: `release_proc` deja en `zone_rel_code` el `proc_xcode` si el
  proceso salía por `exit_current` o `doom_reap`, y 302 (`EXIT_RETIRED`) si lo
  retiró otro (`proc_kill`). `zm_last_gone` lo anota; 301 (`EXIT_HALT`) si fue
  `zone halt`, 300 si fue `cputot`.
- **Decisión** (`zm_smf_exit`, con la zona todavía running): sin `zone halt`
  manual, `always` u `on-failure` con `last_exit` ≠ 0 piden reinicio; con
  `restarts < max` suma uno, deja la zona `exited` y el reinicio pendiente; si
  no, `maintenance`. Nunca más de `max_restarts` reinicios seguidos: no hay
  bucle infinito. `zone halt` y cpu-stopped nunca reinician.
- **Reinicio desde un punto seguro**: `zm_last_gone` corre con IF en 0 (exit,
  IRQ, retiro) y solo anota. En primer plano, `zm_boot_cmd` vuelve a correr la
  zona (`zm_fg_run`) al volver `sched_go`, dentro del mismo comando. En
  segundo plano, `kbd_getc` llama a `zm_restart_poll` cuando el shell espera
  una tecla: fuera de todo comando y sin candados, toma `LK_FS` y `LK_ZONE`
  como un comando (orden estricto) y arranca con `zm_boot_bg_r`. El PIT
  despierta al shell aunque nadie teclee: el reinicio sale sin interacción.
  Sin deadlock con `sched`: el shell nunca espera a un proceso.
- **Comandos** (solo la zona global, permitidos con zonas en segundo plano):
  `zone policy <n> [never|on-failure|always [max]]`, `zone clear <n>`
  (maintenance → defined, `restarts=0`) y `zone stat <n>`. `zone ls` muestra
  ` restart=<p> restarts=<r>/<m>` en toda zona con manifiesto (después de
  `tot=`, antes de `dquota=`); `zone list`, solo si la zona se aparta de lo de
  siempre: las líneas exactas de las pruebas viejas no cambian.
- **Persistencia**: `restart=` y `max_restarts=` opcionales en
  `/etc/zonas/<n>` (y en el manifiesto de `zone create`), después de `dquota`,
  escritos solo si no son never / 3. Los manifiestos de antes cargan igual y
  una zona sin supervisión se guarda byte a byte como antes.

## Códigos (regla `sshhole`)

| Código | Nombre | Cuándo |
|---|---|---|
| 30 | `zona-inexistente` | `zone policy\|clear\|stat` de un nombre que no es zona |
| 50 | `zona-sin-manifiesto` | la global o una zona sin manifiesto |
| 86 | `politica-invalida` | política que no es never, on-failure ni always (`zone policy`, `restart=`) |
| 87 | `max-restarts-invalido` | max fuera de 0..64, sin cifras, con signo o de más (`zone policy`, `max_restarts=`) |
| 88 | `zona-en-mantenimiento` | `zone boot` (y bg, y -88 en la syscall 32) sobre maintenance |
| 89 | `zona-no-en-mantenimiento` | `zone clear` de una zona que no está en maintenance |
| 51..55, 66 | los de siempre | el reinicio no pudo armar el programa: `zone restart <n> fail <c> ...` y maintenance |

Fuera de la zona global todo `zone ...` sigue siendo `zone denied`.
`last_exit`: 0..255 exit, 256 + vector fallo, 300 cputot, 301 halt, 302
proc_kill: ninguno se cruza.

## `tests/qemu_smf01_test.sh`

`make qemu-smf01-test`, también en `make qemu-test`. **7 `ok`, 0 FAIL.** Dos
arranques sobre el mismo disco. Programas existentes: falla (#PF de anillo 3,
last_exit 270), hola y zpget (exit 0), gasta (no termina).

0. Bordes: 30, 50, 86, 87 (65, `x`, `-1`, de más), 89; por defecto never 0/3.
1. f (falla), on-failure 2: `zone boot f` corre 3 veces, 2 `zone restart`, y
   queda `maintenance` con `restarts=2/2` y `last_exit=270` en `zone stat`,
   `zone ls` y `zone list`; `zone-state` `0>1 1>2 2>3 3>2 2>3 3>2 2>6`.
2. `zone boot f` (y `bg`) 88; `zone clear f` → defined `restarts=0`; otra vez
   89; inexistente 30. b (falla), on-failure 1 en segundo plano: se reinicia
   sola sin teclear y queda en maintenance, sin fuga de memoria.
3. p (zpget) y h (hola), exit 0 con on-failure: sin reinicio, `last_exit=0`.
4. g (gasta), always 5 en segundo plano: `zone halt g` → halted, `halt=1`,
   `last_exit=301`, ningún reinicio (`zone-state` `0>1 1>2 2>4`).
5. `zone save` p y f: `restart=on-failure` y `max_restarts=2` tras `autoboot`;
   a mano: sin las claves carga, `restart=sometimes` 86, `max_restarts=99` 87,
   fuera de orden 73.
6. Tras reiniciar QEMU: p y f con on-failure 2, old con never 3; `zone boot f`
   vuelve a dar 2 reinicios y maintenance.

**Contra la base:** con la imagen de `a2e7f80` la prueba falla en el primer
borde (`'zone policy nada on-failure' debía dar 'zone fail 30
zona-inexistente': zone fail 11`), salida 1 (`/tmp/smf01-base-check.log`).

## Batería

`make all && make qemu-test` (OVMF de Homebrew, UEFI incluido): **400 `ok`,
0 `FAIL`, 0 `SKIP`**, salida 0; 7 de ellos son de `qemu_smf01_test.sh`.

Fue la cuarta corrida. Las tres anteriores se cortaron en pruebas de
temporización, con el host cargado por otro QEMU ajeno: `qemu_tcp_test`
(`peak=5`, dos veces; luego 3 de 3 sola y en el prefijo de la batería) y
`qemu_shellpreempt_test` (una tecla perdida por `sendkey` en (b), y el
retiro de (e1) antes de tomar el candado). Comparación alternada de
`qemu_shellpreempt_test`, 5 rondas: la base `a2e7f80` falló 3 de 5 (también
`fs cat /s/k2 durante (b)`) y `smf-01` 1 de 5. No es una regresión de SMF-01.

## Tamaños

`make all`, Copihue v0.45.44.

| | `a2e7f80` | `smf-01` |
|---|---|---|
| `stage2.bin` | 2521 B | 2521 B (tope 4096) |
| `kernel.bin` | 900096 B, 1758 sectores | 909077 B, 1776 sectores (tope 8192) |
| `.bss` | 1071617 B | 1072001 B |
| fin de imagen | `0x5e1601` | `0x5e3a96` (tope `0x800000`) |

`grep -c '^import ' src/kernel/copihue/kernel.lap` = 62.

## Arreglo de CI: fin real de la imagen (`stage2_big_test`)

La CI de la rama (run 51739703199) pasó
414 `ok`, pero falló en `tests/stage2_big_test.sh` con «la memoria en 0x610000
no coincide con el archivo». La etapa 2 no tenía nada que ver.

- **Causa:** el fin de imagen se calculaba como `kernel.bin` + la suma de los
  `res*` de la `.bss` (en `make`, `stage2_big_test.sh` y
  `qemu_bigkernel_test.sh`). `nasm -f bin` empieza la `.bss`
  (`section .bss align=4096`) en el borde de 4 KiB que sigue a
  `.text` + `.data` (`0x4FA253` → `0x4FB000`), y el `align 4096, resb 1` de
  `kstk_area` también rellena. El mapa de nasm (`[map all]`) da
  `__bss_end` = `0xFFFFFFFF80610EE8`, y la suma daba `0x60FE94`. La parte 1
  comparaba desde `0x610000`. Al volcar la memoria, los 3816 bytes de
  `0x610000..0x610EE7` (`cmp -l`: todos en 0, porque es la `.bss` que limpia
  `_start`) diferían del relleno aleatorio, y todo lo demás coincidía. En
  `5237a0a` el fin real es `0x60DD68` (la suma daba `0x60DA6C`): quedaba
  664 B bajo `0x610000` por suerte.
- **Arreglo:** `scripts/kimage_end.sh kernel.bin kernel.asm` imprime el
  inicio y el fin reales de la `.bss` con las alineaciones de nasm. Ante una
  línea de `.bss` que no sabe medir falla, en vez de subestimar. Lo usan los
  tres: `make` imprime `bss 1138408 at 0x4fb000, image end 0x610ee8`;
  `stage2_big_test.sh` compara desde `0x620000` (30 trozos de 64 KiB, y las
  partes 2 y 3 siguen igual); en `qemu_bigkernel_test.sh` las tolerancias
  de 8 KiB pasan a ser igualdades con el `nx map` del kernel en ejecución
  (BIOS y UEFI: `bss 0x806d8000..0x807edee8`, exacto).
- **Batería:** `make qemu-test` (UEFI incluido) **425 `ok`, 0 `FAIL`,
  0 `SKIP`**, salida 0, a la primera.

| `smf-01` actual | |
|---|---|
| `stage2.bin` | 2521 B |
| `kernel.bin` | 1024595 B, 2002 sectores |
| `.bss` | 1138408 B desde `0x4FB000` (la suma de `res*` da 1137729) |
| fin de imagen | `0x610EE8` (antes se informaba `0x60FE94`; tope `0x800000`) |

## Qué queda fuera

- Sin dependencias entre zonas, métodos propios de arranque o parada, ni
  espera entre reinicios (el reinicio es en el próximo punto seguro).
- `restarts` no se olvida con el tiempo: cuenta desde el último arranque
  manual o `zone clear`.
- Una zona con varios procesos se evalúa con el código del último que se va.
- Un reinicio pedido por una zona que arrancó la syscall 32 en primer plano
  corre en segundo plano (desde el shell).

# ZONA-NET-01: IP exclusiva por zona y aislamiento de la red

Rama `zona-net-01`, desde `6a709f4` (main, PR 86: COW-01). Sin push ni PR. Pin
de Copihue sin cambios (v0.45.44). Detalle en `docs/zonas.md`, «IP exclusiva
con zone ip», y `docs/red.md`, «IP exclusiva por zona (ZONA-NET-01)».

## Paso 0: inventario (cómo estaba en `6a709f4`)

- **Zonas** (`zone.lap`, `zman.lap`): `zone_ip[8]` y la clave `ip=` del
  manifiesto (`zm_ip`: 60 mal formada, 62 reservada, 61 duplicada, con
  `zm_ipskip` para no contar la propia). `zone_local_ip` daba la IP de la
  global a toda zona sin manifiesto (`zone_st == 0`) aunque tuviera
  `zone_ip`, y `zone_ip` a las con manifiesto. No había comando para cambiar la
  IP de una zona ya creada.
- **Red** (`net.lap`): `net_ip_live` = la global, o `zone_ip` de una zona con
  manifiesto `running` (ARP y entrada); `net_sock_lip` ata `bind`/`listen` a la
  IP de la zona del proceso (-99 otra, -101 sin IP). El eco ICMP y el
  port-unreachable salen de la IP a la que iba el paquete.
- **UDP/TCP** (`udp.lap`, `tcp.lap`): entrega por (IP destino, puerto) y por
  (IP destino, puerto, par); lo que sale lleva la IP del socket (`udp_lip`,
  `tc_lip`). El único hueco: un socket abierto por un proceso de la global que
  después pasa a una zona con IP propia (syscall 9) seguía recibiendo y
  mandando con `10.0.2.15`. Y los TCB huérfanos (TIME_WAIT) de una IP que una
  zona deja quedaban vivos para la siguiente dueña.
- **Persistencia** (`zpersist.lap`): `ip=<A.B.C.D|->` obligatoria en
  `/etc/zonas/<nombre>`.
- **Shell** (`shell.lap`, `lock.lap`): `cmd_locks` y `bg_cmd_ok` por
  subcomando; `LKB_ZONE | LKB_NET` para lo que toca zonas y sockets.

## Qué se hizo

1. **`zone ip <nombre> [a.b.c.d|off]`** (`zm_ip_cmd`): mostrar (`ip=` y
   `local=`), poner o quitar la IP exclusiva de una zona existente, con o sin
   manifiesto. `zm_ip` para el valor. Códigos: 30 zona inexistente, 85 la
   global (nuevo), 63 argumento de más, 84 zona en marcha (nuevo: running o
   con procesos), 60, 62, 61. Bajo `LK_ZONE | LK_NET`, con IF en 0 al escribir
   `zone_ip`, y permitido con zonas en segundo plano.
2. **`zone_local_ip`**: la IP exclusiva manda siempre; sin ella, todo igual que
   antes. **`net_ip_live`**: una zona sin manifiesto con IP está viva si existe
   y tiene las syscalls de red; una con manifiesto, solo `running` (la regla de
   `qemu_zoneip_test.sh` sigue: `halted` no contesta ARP).
3. **`net_sock_zone_ok`**: segundo candado en `udp_rx`, `tcp_rx_main`
   (conexión y escuchador) y `send` de UDP y TCP (-99): el socket tiene que ser
   de la zona dueña de su IP. Cierra el hueco de la syscall 9. Contador `net ip
   drop=`.
4. **`zone_ip_set` / `tcp_drop_lip`**: al dejar una IP se sueltan los TCB
   huérfanos atados a ella (también en `zone destroy`).
5. **Visibilidad**: `zone ip`, `zone list`, `zone ls` (` ip=` al final, solo
   con IP exclusiva: las líneas de siempre no cambian), `zone show` y `net stat`
   (`net ip ... viva=`).
6. **Persistencia**: `zone save` escribe `ip=`; `zp_parse` acepta un manifiesto
   guardado sin línea `ip=` (carga sin IP).
7. **Prueba**: `src/user/zeco.lap` (eco UDP etiquetado, `zone eco`, en
   `user_imgs.lap`), `udp kbind|kq|kclose` (socket del kernel en la global) y
   `tests/qemu_zonanet01_test.sh` (`make qemu-zonanet01-test`, en `make
   qemu-test`).

## Decisiones

- 84 y 85 en vez de 81..83: -80..-83 ya son de `mem_stat` y los códigos de zona
  viajan con signo menos por la syscall 32; ningún centinela vale dos cosas.
- La zona en marcha se rechaza (84) en vez de cambiar la IP en caliente: sus
  sockets están atados a la IP vieja y no hay forma limpia de moverlos.
- Las zonas sin manifiesto con IP no tienen estados: viven mientras existan con
  `zone net`, como la global. Su IP no se guarda (`zone save` es solo de zonas
  con manifiesto, 50).
- La global escucha con un socket del kernel porque con zonas en segundo plano
  el shell no arma procesos (`shell busy`).
- `socat` manda un datagrama vacío al cerrar la entrada; la prueba usa
  `shut-none` para que cada pregunta sea un solo datagrama.

## Tamaños

Copihue v0.45.44, `make all`.

| | `6a709f4` | ZONA-NET-01 |
|---|---|---|
| `stage2.bin` | 2521 B | 2521 B (tope 4096) |
| `kernel.bin` | 998935 B, 1952 sectores | 1015723 B, 1984 sectores (tope 8192) |
| `.bss` | 1137345 B | 1137345 B (sin cambio) |
| fin de imagen | `0x6098d8` | `0x60da6c` (tope `0x800000`) |
| `zeco` (AXE2) | — | 4163 B, texto 4096, 2 páginas |

## Verificación contra la base

`tests/qemu_zonanet01_test.sh` contra la imagen de `6a709f4` compilada en un
worktree temporal (`build/wt-base`, borrado después): **falla**, salida 1,
`FAIL: qemu_zonanet01_test (99 comprobaciones)`, 0 `ok` (la base no tiene `zone
ip`, `zone eco` ni `udp kbind`: `zone fail 11`, `udp fail arg`). Log completo en
`docs/zonanet01-vs-base-6a709f4.log`. En `zona-net-01`: **pasa**, 10 `ok`,
`PASS: qemu_zonanet01_test`.

## Batería

`make qemu-test` completo (UEFI incluido): **418 `ok`, 0 `FAIL`, 0 `SKIP`**,
salida 0. Las apariciones de «FAIL» dentro de líneas `ok` son las que la prueba
de UEFI espera a propósito. `qemu_zoneip_test`, `qemu_zpersist_test`,
`qemu_zquota_test`, `qemu_red04_test` y las demás pasan sin cambios; la nueva,
`PASS: qemu_zonanet01_test` (`docs/zonanet01-vs-zona-net-01.log`).

El eco ICMP desde la IP de la zona se verificó leyendo el código
(`net_send_echo_reply` intercambia origen y destino): slirp no reenvía ICMP del
anfitrión al invitado, así que no hay prueba de ping a una IP de zona.

## Pedidos a Copihue

Ninguno: v0.45.44 compiló todo sin cambios; `docs/PEDIDOS_COPIHUE.md` sin
cambios.

# OBS-02: historial de comandos (`history`, flechas) y `top`

Rama `obs-02`, desde `693709f` (main, PR 93: HTTP-02). Sin push ni PR. Pin de
Copihue sin cambios (`COPIHUE_COMMIT ?= v0.45.44`). Sin Python: kernel en
Copihue, prueba en bash. `kernel.lap` sigue con **62 `import`** (63 archivos
fuente, tope 64): ningún `import` ni `*_img.lap` nuevo; el código va en
`keyboard.lap`, `shell.lap` y `pmm.lap`. Detalle en `docs/trace.md`
(«Historial y `top` (OBS-02)»).

## Inventario (cómo estaba en `693709f`)

- **keyboard.lap**: set 1; `0xE0` y `0xE1` dejaban `kbd_ext = 1` y el byte
  siguiente se descartaba entero (las flechas no llegaban al shell).
  `kbd_push` cuenta `kbd_chars` y `kbd_lost`.
- **shell.lap**: `read_line` con `line[80]` (79 bytes), solo retroceso; sin
  historial. `bg_cmd_ok` y `cmd_locks` deciden qué corre con zonas en segundo
  plano y con qué candados. No había `uptime` ni `top`.
- **sched.lap / zman.lap**: `ps` (`proc_state`, `proc_pid`, `proc_zone`,
  `proc_ticks`) y `zone list` (`zone_live`, `zone_st`, `zone_pages`,
  `zone_cap`, `zone_dquota`) bajo `LK_ZONE`.
- **lock.lap**: orden estricto FS → ZONE → NET → CON; `lock` cuenta
  `bug`, `viejos` y `desorden`.
- **pmm.lap**: `pmm_free`, sin total.

## Qué hay

- **Flechas**: `E0 48` → `KBD_UP` (`0x81`), `E0 50` → `KBD_DOWN` (`0x82`), en la
  cola como cualquier tecla. Break (`E0 C8`, `E0 D0`), otras extendidas y
  `E0 2A`/`E0 AA` se descartan; `0xE1` deja `kbd_ext = 2` y su byte siguiente
  se descarta como antes.
- **Historial**: anillo de 16 × 80 bytes en la `.bss`; `shell_run` guarda cada
  línea no vacía distinta de la anterior. Arriba/abajo reemplazan la línea en
  pantalla y búfer; abajo desde la más nueva la deja vacía.
- **Comandos**: `history`, `history clear`, `uptime`, `top`; los cuatro con
  zonas en segundo plano. `top` toma `LK_ZONE` y copia con IF = 0 lo que se
  mueve (ticks, marcos, páginas, estado y ticks de procesos) antes de imprimir.

## Errores (regla `sshhole`)

| Línea | Causa |
|---|---|
| `history fail 1 subcomando-desconocido (uso: history [clear])` | `history <x>` con x distinto de `clear` |
| `history fail 2 sobra-argumento (uso: history [clear])` | `history clear <algo>` (no vacía) |
| `top fail 1 sobra-argumento (uso: top)` | `top <algo>` |
| `uptime fail 1 sobra-argumento (uso: uptime)` | `uptime <algo>` |

`history vacio` solo es «no hay entradas»; no es un error.

## `tests/qemu_obs02_test.sh`

`make qemu-obs02-test`, también en `make qemu-test`. **11 `ok`, 0 FAIL.**

1. (A) `history clear` vacía; `echo primero`, `version`, `uptime`, `uptime`
   (sin duplicado) y `history` en orden.
2. (B1) `sendkey up` + `ret` vuelve a correr `history`, sin guardarlo dos veces.
3. (B2) up up → `uptime`; 20 × up se queda en la más vieja; up up up down → la
   de al lado.
4. (B3) up down y `echo nada` + down dejan la línea vacía; historial exacto.
5. (B4) `kbd_lost 0`; anillo de 16 que pisa las más viejas.
6. (C) errores de `history`, `top`, `uptime`, cada uno su línea.
7. (D) `top` sin zonas: `zonas=1 activas=0 procesos=0`, global, sin procesos.
8. (E1) `top` con `g1` (gasta, `mem=16`, `dquota 50`) en segundo plano:
   `zonas=2 activas=1 procesos=1`, fila de g1 y de su proceso; los ticks suben.
9. (E2) `history`, up + `ret` y `rep 30 top;history;ps` sin `shell busy` ni
   deadlock; `lock` libre, `bug=0 viejos=0 desorden=0`.
10. (E3) `zone halt g1` con `pag=0`; `top` halted, `procesos=0`.
11. Cierre (`ok   qemu_obs02_test`).

**Contra la base `693709f`** (árbol de `git archive` en `/tmp/obs02-base`,
compilado con el mismo Copihue v0.45.44, borrado después) **falla** con salida 1
en el primer paso:

```
FAIL: falta la línea 'history clear ok' (history clear|unknown command: history (try 'help')|lapageria> )
```

## Batería

`make all && make qemu-test` (OVMF de Homebrew, UEFI incluido): **412 `ok`,
0 `FAIL`, 0 `SKIP`**, salida 0; 11 de ellos son de `qemu_obs02_test.sh`.
Las únicas apariciones de «FAIL» están dentro de líneas `ok` (las
`uefi: FAIL step=...` esperadas). Tres corridas anteriores se cortaron en
pruebas que dependen de tiempos, con la máquina cargada por otros procesos
(load ~13-16):

- `qemu_dtrace2_test` r4 dos veces (`kbd_lost subió 9` y `12`, esperaba 13):
  140 teclas tienen que entrar durante `spin 500`; con el monitor lento el
  spin termina antes (el shell lee 4 teclas) o QEMU pierde una. Las teclas
  `a` no pasan por el código nuevo de `kbd_on_scancode` (no son `E0`). Sola
  pasó 5 de 5 con `kbd_lost` +13 exacto.
- `qemu_shellpreempt_test` (b) una vez: la línea `rep 150 fs write ...`
  (tecleada sin esperar prompt) no corrió y la prueba leyó el `rep fin` del
  `rep 250` anterior. No hay teclas extendidas en esa prueba. Sola pasó
  entera.

La cuarta batería completa pasó entera.

## Tamaños

`make all`, Copihue v0.45.44.

| | `693709f` | `obs-02` |
|---|---|---|
| `stage2.bin` | 2521 B | 2521 B (tope 4096) |
| `kernel.bin` | 953350 B, 1863 sectores | 958164 B, 1872 sectores (tope 8192) |
| `.bss` | 1071809 B | 1073857 B |
| fin de imagen | `0x5ee6c7` | `0x5f0195` (tope `0x800000`) |

## Qué queda fuera

- Sin flechas izquierda/derecha ni edición a mitad de línea; sin búsqueda en
  el historial ni `!n`.
- El historial vive en RAM: no sobrevive al reinicio.
- Una línea que con el prompt pasa de 80 columnas se parte en la pantalla y
  los retrocesos no vuelven a la fila de arriba (igual que el retroceso de
  siempre).
- `top` es una instantánea, no se refresca solo; no muestra bloques usados
  por zona (eso pediría `LK_FS`; está en `zone dquota` y `fs stat`).


# FS-04: `fs cp`, `fs mv` atómico COW y `fs rm -r` seguro en FS v2

Rama `fs-04`, empezada desde `9e47e80` (main, PR 90: ZONA-QUOTA-01). Sin push
ni PR. Pin de Copihue sin cambios (`COPIHUE_COMMIT ?= v0.45.34`). Sin Python:
kernel en Copihue, pruebas en bash. Sin cambios en el formato del disco (FS v2:
`AFS1` v2, `AINO`, snapshots). `kernel.lap` sigue con **62 `import`** (63
archivos fuente, tope 64): ningún `*_img.lap` nuevo; todo el código nuevo va en
`fs.lap` y `shell.lap`. Detalle en `docs/fs.md` («Copiar y mover (FS-04)»,
«Borrado recursivo (`fs rm -r`)», «Prueba FS-04»).

## Qué hay

- **`fs cp <origen> <destino>`** (`fs_cp`): copia un archivo regular, chico o
  con bloque indirecto (hasta 72 KiB). Lee cada bloque con su CRC
  (`fs_read_ino`) y escribe bloques e inodo nuevos (`fs_file_store`), en un
  solo commit. Un destino que ya es archivo se reemplaza (copy-on-write: la
  entrada pasa al inodo nuevo y `fs_gc` libera el viejo si nadie más lo usa).
  El origen, sus bloques y los snapshots no se tocan; la copia no comparte
  bloques con el origen.
- **`fs mv <origen> <destino>`** (`fs_mv`): mueve o renombra un archivo o un
  directorio con todo lo de abajo, también entre directorios distintos, sin
  copiar datos (la entrada nueva apunta al mismo inodo). `fs_publish` se parte
  en **`fs_climb`** (reescribe la cadena de directorios hasta una raíz nueva,
  en memoria) + `fs_gc` + `fs_commit`. `fs mv` sube dos veces (sacar el
  origen; en ese árbol intermedio, poner el destino) y publica **un solo
  superbloque**. Hasta ese commit el disco tiene el árbol de antes.
- **Validación antes de asignar.** Todo se mira en el árbol vivo sin escribir;
  un error a mitad de camino (disco lleno) no publica: el superbloque del
  disco no cambia y los bloques escritos siguen libres en su bitmap. Ni árbol
  a medias ni bloques filtrados.
- **Cuota de zona** (ZONA-QUOTA-01): `fs cp` y `fs mv` hacia
  `/zonas/<nombre>/...` de una zona viva con `dquota` cuentan antes de asignar
  (`fs_write_delta` en cp; en mv, lo que alcanza el origen, más un bloque si
  el directorio crece, menos lo que se pisa). Dentro de la misma zona, mv no
  se cuenta.
- **`fs rm -r`**: revisado, sin cambios de código. Ya rechaza `/` (21),
  `/zonas` y `/zonas/<nombre>` (22) y componentes vacíos, `.` o `..` (23)
  antes de tocar el disco, da 7 si no existe, desenlaza en un solo commit y
  libera por alcanzabilidad (`fs_gc` / `fs_reach_run`) solo lo que ni la raíz
  viva ni un snapshot alcanzan, con el mapa `fs_reach` y la pila fija
  `fs_stk[1100]` en `.bss` (cada bloque entra una vez; tope 1024 bloques).
  `zone rm` y `tests/qemu_fs3_test.sh` siguen igual.
- **Shell**: `fs cp ok` / `fs mv ok`, o `fs cp|mv fail <código> <motivo>`
  (`fs old version` para el 12). Entran en `bg_cmd_ok`, bajo `LK_FS` como
  `fs write` y `fs rm`.

## Códigos (regla `sshhole`)

| Código | Motivo | Causa |
|---|---|---|
| 11 | `argumentos` | falta una ruta, sobra un argumento, ruta de más de 63 bytes |
| 21 / 31 | `origen-raiz` / `destino-raiz` | `/` |
| 22 / 32 | `origen-zona` / `destino-zona` | `/zonas` o `/zonas/<nombre>` |
| 23 / 33 | `origen-componente` / `destino-componente` | componente vacío, `.` o `..` |
| 30 / 40 | `origen-nombre` / `destino-nombre` | nombre que el fs no acepta (más de 15 bytes, más de 8 niveles) |
| 7 | `origen-inexistente` | el origen no existe |
| 41 | `destino-sin-padre` | el padre del destino no existe |
| 42 | `destino-padre-archivo` | el camino del destino pasa por un archivo |
| 34 | `origen-directorio` | `cp` de un directorio |
| 35 | `destino-directorio` | `cp` sobre un directorio |
| 36 | `archivo-sobre-directorio` | `mv` de un archivo sobre un directorio |
| 37 | `directorio-sobre-archivo` | `mv` de un directorio sobre un archivo |
| 14 | `directorio-no-vacio` | `mv` sobre un directorio con contenido |
| 38 | `dentro-de-si-mismo` | `mv` de un directorio dentro de sí mismo o de su subárbol |
| 43 | `directorio-lleno` | el directorio destino ya tiene 64 entradas |
| 44 | `cuota-de-zona` | no cabe en la cuota de disco de la zona destino |
| 6 | `sin-espacio` | disco sin bloques libres |
| 5, 8, 1..4 | `crc`, `fs-roto`, `disco` | los de siempre |

`fs rm -r`: 21, 22, 23 (`fs rm -r refused: ...`), 7 (`fs fail 7`).

## `tests/qemu_fs04_test.sh`

`make qemu-fs04-test`, también en `make qemu-test`. **12 `ok`, 0 FAIL.** La
generación publicada se lee del `data.img` (offset 8 de los LBA 4 y 6) para
comprobar un commit por operación y ninguno por rechazo.

1. (A1) `fs cp` chico: contenido, inodo y bloque propios, +3 bloques;
   independencia y snapshot (`fs diff` exacto).
2. (A2) `fs cp` de 14 KiB con indirecto: mismo CRC, 28 bloques propios, +30;
   cambiar copia u origen no toca al otro; `fs rollback` trae el patrón.
3. (A3) `fs cp` sobre un archivo existente: reemplazo en un commit.
4. (A4) 14 rechazos de `fs cp` con su código, sin publicar.
5. (A5) directorio de 64 entradas: 43 para cp y mv; renombrar adentro entra.
6. (A6) disco lleno: 6 para cp y mv, generación y scrub iguales, `huerfanos=0`.
7. (B1) `fs mv` de archivo (mismo inodo) y de directorio con 12 KiB entre
   subdirectorios con snapshot encima (+4, `fs diff` exacto), renombre.
8. (B2) 23 rechazos de `fs mv` (16 códigos distintos), sin publicar.
9. (B3) `fs mv` sobre directorio vacío; todo persiste tras reiniciar QEMU.
10. (C) `fs rm -r` con snapshot: libera exactamente 6, `solo_snaps=52`,
    snapshot intacto (`fs diff`, `fs snap`, `fs rollback` 20 KiB); al borrar
    el snapshot vuelve a 6; rechazos sin publicar.
11. (D) cuota de zona: 44 para cp y mv que no caben; con más cuota, entra.
12. Cierre.

## Batería

`make all && make qemu-test` (OVMF de Homebrew, UEFI incluido): **393 `ok`,
0 `FAIL`, 0 `SKIP`**, salida 0 (41 min); 12 de ellos son de
`qemu_fs04_test.sh`. Las únicas apariciones de «FAIL» están dentro de líneas
`ok` (las `uefi: FAIL step=...` esperadas). `make qemu-fs04-test`, `make qemu-fs3-test` (12 `ok`) y
`make qemu-fs03-test` también pasan solos.

## Tamaños

`make all`, Copihue v0.45.34.

| | `9e47e80` | `fs-04` |
|---|---|---|
| `stage2.bin` | 2521 B | 2521 B (tope 4096) |
| `kernel.bin` | 891172 B | 900096 B, 1758 sectores (tope 8192) |
| `.bss` | 1071297 B | 1071617 B |
| fin de imagen | `0x5df1e5` | `0x5e1601` (tope `0x800000`) |

## Qué queda fuera

- `fs cp` no copia directorios (no hay `cp -r`); `fs mv` no pisa un directorio
  con contenido.
- La cuota de `fs mv` hacia una zona es una cota: cuenta todo lo que alcanza
  el origen aunque parte ya esté en la zona. `fs write` y `fs append` del shell
  siguen sin mirar la cuota.
- Una entrada movida o renombrada va al final de su directorio.


# HTTP-02: archivos de /www y observabilidad en vivo (/zonas, /fs) en httpd

Rama `http-02`, desde `a33aacb` (main, PR 89: RED-04). Sin push ni PR. Pin de
Copihue sin cambios (`COPIHUE_COMMIT ?= v0.45.34`). Nada de Python: kernel y
httpd en Copihue, prueba en bash. Ningún `import` ni `*_img.lap` nuevo:
`grep -c '^import ' src/kernel/copihue/kernel.lap` sigue en **62**.

## Inventario (cómo estaba en `a33aacb`)

- **httpd.lap**: `/` (página fija con el lema y `sitio`), `/estado`, 404,
  501, 400. Lee archivos solo con la syscall 7: nombre de 16 bytes y 64 bytes
  de datos, sin directorios útiles para un sitio.
- **usermode.lap**: `sys_user` → `lk_sys_enter` → `sys_body` →
  `lk_drop_owner`; números hasta el 32.
- **lock.lap**: la 6 y la 7 toman `LK_FS | LK_ZONE` juntos al entrar; orden
  estricto FS → ZONE → NET → CON.
- **zone.lap / zman.lap**: `zone_gate` niega con -1 todo número fuera de la
  máscara; un manifiesto no puede pedir nada desde el 32. La prueba de
  ataques de zona (`zona.lap`, `qemu_shell_test.sh`) exige -1 en cada número
  fuera de la máscara y `niega=91` exacto.
- **fs.lap**: `fs_walk`, `fs_dt_find`, `fs_ino_load`, `fs_ino_blocks`; error
  7 no existe, 13 tipo, 11 ruta, 8 roto; `blk_read` da 5 si el CRC no calza.

## Diseño

- **Syscall 33 `www_read(buf, max, off) -> (bytes, tamaño)`** (zone.lap). La
  ruta, relativa a `/www`, en la página de E/S + `0x800`. El kernel la
  revalida (`www_rel_ok`) y arma `/www/<ruta>` o, en una zona,
  `/zonas/<nombre>/www/<ruta>`. Copia hasta 4096 bytes desde `off`
  directo al búfer del usuario (`uptr_range_ok`); httpd manda el archivo de a
  trozos. Códigos propios: -5 E/S, -7 no existe, -13 ruta, -14 búfer, -19 sin
  FS v2, -20 nombre del medio no es directorio, -21 directorio, -22 args.
- **Syscall 34 `obs(tipo, buf, max)`**: registros binarios de las zonas vivas
  (tipo 1) y del superbloque vivo (tipo 2); httpd los formatea en texto.
- **Zonas**: las dos son bits normales de la máscara. `zone create` no las
  da; un manifiesto puede pedir la 33 (`zm_sys_allowed`), nunca la 34. Así la
  34 es solo de la global y la prueba de ataques de zona sigue viendo -1 en
  todo número que no tiene (un primer intento con códigos propios rompía
  `niega=91`; se descartó).
- **Candados**: las dos con `LK_FS | LK_ZONE` en `lk_sys_mask`, como la 6 y
  la 7: se toman juntos al entrar, en orden, y no duermen. `lock` queda con
  `viejos=0 bug=0 desorden=0` en la prueba.
- **httpd**: `/estado`, `/zonas`, `/fs` se enrutan antes que `/www`. `/` sirve
  `/www/index.html` o, si no existe / no hay FS v2 / la zona no tiene la 33,
  la página de siempre. Validación estricta antes del FS (`ruta_ok`).

| Hecho | HTTP |
|---|---|
| ruta mala (`..`, `.`, `//`, `\`, `%`, `#`, control, NUL, >= 0x7f, consulta en archivo, > 63 bytes, nombre > 15) | 400 |
| directorio; zona sin la 33; `/zonas` o `/fs` fuera de la global | 403 |
| no existe (o nombre del medio es archivo, o sin FS v2) | 404 |
| error de disco (CRC), código inesperado | 500 |
| `/fs` sin FS v2 | 503 |

## Prueba

`tests/qemu_http02_test.sh` (en `make qemu-test` después de
`qemu_http_test.sh`; también `make qemu-http02-test`). Pasos (a)–(h), detalle
en docs/red.md, «HTTP-02». Arma `/www` con `fs mkdir`/`fs write` desde el
shell, compara `/fs` con `fs stat` y `/zonas` con `zone ls`, provoca un 500
real con `fs corrupt`, manda 26 rutas malas en crudo con socat (curl
normaliza `..`) y prueba una zona sin la 33 y otra con manifiesto que la pide
(IP 10.0.2.16, en segundo plano).

**Contra la base `a33aacb`** (la imagen compilada del árbol limpio antes de
cualquier cambio, guardada aparte) **falla** con salida 1 en (a):

```
FAIL: cuerpo: esperaba [<h1>hola desde www</h1>], llegó [<!DOCTYPE html>|<html><head>...
```

En `http-02`: `qemu_http_test.sh` pasa sin cambios (`freed=13`: httpd pasa de
4 a 7 páginas) y `qemu_http02_test.sh` pasa entero.

`make qemu-test` completo, con UEFI (`OVMF_CODE=/opt/homebrew/share/qemu/edk2-x86_64-code.fd`):
**378 `ok`**, 0 FAIL, 0 SKIP.

| | `a33aacb` | HTTP-02 |
|---|---|---|
| `stage2.bin` | 2521 B | 2521 B (tope 4096) |
| `kernel.bin` | 883056 B | 936310 B (+53254, casi todo la imagen de httpd), 1829 sectores (tope 8192) |
| `.bss` | 1071257 B | 1071449 B (+192) |
| fin de imagen | `0x5dd209` | `0x5ea2cf` (tope `0x800000`) |
| `httpd.axe` | 9097 B, 4 páginas | 18144 B, 7 páginas |

## Qué NO se hizo

- Sin listado de directorios, sin `Range`, sin `If-Modified-Since`, sin
  percent-decoding (un `%` es 400 a propósito).
- `/fs` da el bitmap (total, usados, libres) y los snapshots; el desglose
  vivo / solo snapshots / huérfanos sigue en `fs stat` del shell (necesita el
  barrido entero).
- Si el archivo cambia entre dos trozos, httpd corta la conexión (el cliente
  ve menos bytes que `Content-Length`), nunca mezcla archivos.
