# Changelog

Lapageria rosea es el nombre científico del copihue; antes AtomicOS.

Las notas de las versiones Tempo (hasta v5.2.2) están en el historial de git,
en el commit `355f4ec7438239f0062988512a5c9f585da8cc57`. La etiqueta propuesta
para ese commit es `legacy-tempo`.

MEM-SEC-01, seguridad de memoria estilo OpenBSD (W^X estricto, NX, guardas de
pila, `#PF` clasificado), desde `25745ba` (PR 102, APIC-01). Pin de Copihue sin
cambios (v0.45.47). Un archivo fuente nuevo, `src/kernel/copihue/memsec.lap`,
importado después de `vm.lap` y en `COPIHUE_KERNEL_SRC`; cuatro programas de
usuario (`src/user/msnx.lap`, `mswx.lap`, `msguard.lap`, `msmap.lap`).
docs/memsec.md.

- EFER.NXE y CR0.WP: siguen en `nx_init`, el mismo camino por BIOS y por UEFI;
  `memsec` los lee en vivo (`nxe=1 wp=1 wx=on cpu_nx=1` en los dos). Sin NX en
  la CPU, CR0.WP se prende igual y `memsec` dice `nxe=0 wx=off cpu_nx=0`.
- Mapeador (`paging.lap`): con NXE, `map_in` y `protect_in` niegan toda hoja
  W+X con `MAP_E_WX` (18) antes de bajar por las tablas (sin tabla ni hoja
  nueva) y suben `wx_map_denied`. `MAP_E_GUARD` (19): `map_user_r` (sched.lap,
  nueva; `map_user` la envuelve) no mapea nunca la guarda del proceso.
- Guardas: `proc_guard[pi]` (`0x40E000` AXE1, `0x411000` AXE2), fijada por
  `legacy_fill` e `image_fill`, heredada por fork, guardada y repuesta por
  exec desde anillo 3. El AXE1 arma siempre la guarda: `build_guard` desaparece
  (todos los que llamaban lo ponían en 1).
- `#PF` de anillo 3 (`exc14` → `ms_note`): `guard` (no presente en la
  guarda), `nx` (fetch de una hoja de usuario con NX), `wx` (escritura en una
  hoja de usuario sin W ni `PTE_COW`) u `other`, cada una con su contador; el
  kill agrega `memsec kill kind=<clase> pid=<n> err=... cr2=...`.
- Syscall 36 `mem_map(va, prot)` en `0x600000..0x6FFFFF`: RW+NX, RX o R (W+NX
  primero, `protect_in` después); W+X -90, guarda -91, rango -92, ya mapeada
  -93, sin marco -94, prot -95, sin planificador -96, cuota -97. Toma `LK_ZONE`.
- Shell: `memsec` (estado, contadores, hojas reales de `.text`/`.data`/`.bss`/
  pila del shell, `kguard=24/24`, `wx_leaves`, política de usuario, último
  `#PF`), `memsec test-wx-map` (rechazo en anillo 0, `denied=2`), `memsec
  plant`; `memsec fail 2 unknown` y `memsec fail 1 args`.
- Prueba: `tests/qemu_memsec01_test.sh` (`make qemu-memsec01-test`, en `make
  qemu-test`), BIOS y UEFI: 10 `ok` cada uno y `PASS qemu_memsec01_test (BIOS
  y UEFI)`. Contra `25745ba` falla con salida 1 (`unknown command: memsec`;
  docs/memsec01-vs-base-25745ba.log).
- `make qemu-test` (OVMF de Homebrew, UEFI incluido, `/usr/sbin:/sbin` en el
  PATH): 516 `ok`, 0 `FAIL`, 0 `SKIP`, salida 0; 20 `ok` son de
  `qemu_memsec01_test.sh`. Los cuatro «FAIL» de la salida están dentro de
  líneas `ok` (las `uefi: FAIL step=...` esperadas y el «sin FAIL» de la
  prueba de CPU).
- Tamaños: `boot.bin` 512 B, `stage2.bin` 2490 B, `kernel.bin` 1204335 B
  (2353 sectores; base 1174770 B), `.bss` 1182328 B en `0x527000`, fin de
  imagen `0x647a78` (base `0x63fa78`, tope `0x800000`).

PIN52, pin de Copihue v0.45.51 → v0.45.52 (`d0befa3`), en la rama `pin-v0.45.50` (PR 103),
tras mergear `origin/main` `d659d66` (PR 105, ACPI-01). El árbol compila sin
errores ni avisos con v0.45.52; no hizo falta cambiar código.

- v0.45.52 (190, 191, 192): el mapa de `--flat` ya no tiene tope de 2048
  etiquetas ni 64 secciones; el ensamblador propio acepta `$`, byte a byte
  igual a `nasm`; una sección vacía fuera de imagen en `--flat --elf` ya no
  da error falso; las tablas de traits, métodos e `impl` crecen con el
  programa. Nada de esto cambia el código del kernel.
- Se conserva el merge de `d659d66` (ACPI-01 y FS-06) y el arreglo de la
  carrera de `tests/qemu_smf01_test.sh`.
- `kernel.bin` (1209745 B, 2363 sectores), `stage2.bin` (2566 B), el cargador
  UEFI (`loader.bin` 8506 B) y los 72 `.axe`/`.sizes` de usuario son
  idénticos byte a byte (`cmp`) a los de v0.45.51 sobre el mismo árbol.
  `.bss` 1190520 B en `0x528000`, fin de imagen `0x64aa78`.
- El `make qemu-test` completo lo corre el CI del PR 103.

PIN51, pin de Copihue v0.45.50 → v0.45.51 (`08d74e8`), sobre `f6aa112`
(PR 104, FS-06), en la rama `pin-v0.45.50` (PR 103). El árbol compila sin
errores ni avisos con v0.45.51; no hizo falta cambiar código del kernel.

- v0.45.51 (187, 188, 189): `--flat` emite también `--sizes`, `--elf`,
  `--axe1` y `--axe2` desde el ensamblador propio, byte a byte igual a
  `nasm`; más de 64 copias por clase genérica (hasta 4096); inicializadores
  globales validados con el mismo tipo que un `let` local; mensajes de tipos
  de más de 128 niveles acortados. Nada de esto cambia el código del kernel.
- `tests/qemu_smf01_test.sh`: corrige una carrera. `gasta` escribe una sola
  vez al arrancar; si sale después del prompt de `zone boot g bg`, el shell
  reimprime el prompt recién con la tecla siguiente, y ese prompt extra hacía
  que `want` leyera la salida antes de tiempo. Ahora, si el serial no termina
  en el prompt, un `ret` con la línea vacía saca el prompt reimpreso y el
  propio, y se esperan los dos. Además `want` relee la ventana hasta 5 s
  hasta que aparece la línea exacta y la cierra el prompt siguiente; si no,
  falla igual que antes. Sin Python.
- Prueba local: `bash tests/qemu_smf01_test.sh build/lapageriaos.img` 2 veces,
  2/2 `PASS: qemu_smf01_test` (7 `ok` cada una, 0 `FAIL`). El
  `make qemu-test` completo lo corre el CI del PR 103.
- Tamaños con v0.45.51 sobre `f6aa112`: `stage2.bin` 2490 B, `kernel.bin`
  1187345 B, `.bss` 1186424 B en `0x522000`, fin de imagen `0x643a78`.

PIN50, pin de Copihue v0.45.47 → v0.45.50 (`cc5652c`), desde `6b062e0`
(PR 100, HTTP-03). Salta v0.45.48 y v0.45.49. El árbol compila sin errores
ni avisos con v0.45.50; no hizo falta cambiar código del kernel.

- v0.45.48 (181, 182): nombres de más de 95 bytes sin cortar en operandos de
  globales y en el ensamblador propio; mensajes de rango de constantes con la
  expresión del fuente. El nombre más largo del árbol (también en
  `kernel.asm` y `loader.asm`) tiene 28 bytes: no cambia nada.
- v0.45.49 (183, 184): en bits 16 es error nombrar una etiqueta sobre
  `0xFFFF`; `boot.lap` (`--boot`) y `stage2.lap` (`--flat 0x8200`, 2490 B)
  compilan sin error y salen iguales. Tipos escritos de más de 159 bytes sin
  corte y mensajes de cast de constante: no alcanzan al árbol.
- v0.45.50 (183, 186, 188): `--flat` de 64 bits sale del ensamblador propio
  de Copihue. Lo usan los programas de usuario (`--flat 0x400000`, con y sin
  `--axe2`) y el cargador UEFI (`--flat 0x1000 --pic`): mismos bytes. El
  kernel se sigue armando con `-S` + `nasm` (sin tocar el Makefile);
  `copihue --flat 0xFFFFFFFF80400000` directo sobre `kernel.lap` da también
  el mismo `kernel.bin`. `**T`, `[*T; N]` con nombres largos y genéricos
  anidados no aparecen en el árbol; ningún `asm("...")` de bits 16 nombra
  etiquetas sobre `0xFFFF` (sin aviso).
- `boot.bin` (512 B), `stage2.bin` (2490 B), `kernel.bin` (1152964 B, 2252
  sectores), `lapageriaos.img`, el cargador UEFI (`loader.bin` 7368 B,
  `BOOTX64.EFI` 8704 B) y todos los `.axe`, `.sizes`, `.bin` de usuario son
  idénticos byte a byte (`cmp`) a los de `6b062e0` con v0.45.47; `kernel.asm`
  y `loader.asm` difieren solo en la cabecera. `.bss` 1141368 B en
  `0x51a000`, fin de imagen `0x630a78`, como en la base.
- `make qemu-test` completo con UEFI: **462 `ok`**, 13 `PASS:`, 0 `FAIL`, 0
  `SKIP`, salida 0 (log en `docs/pin50-qemu-test.log`); una corrida anterior
  se cortó en `qemu_zoneip_test` por `FAIL: falta tcpdump` (el PATH de la
  sesión no tenía `/usr/sbin`; sin fallos de prueba hasta ahí).
  `make copihue-gaps-test` 3 `ok`, salida 0.

ACPI-01, parser ACPI (RSDP, RSDT/XSDT y MADT) por BIOS y por UEFI, desde
`25745ba` (PR 102, APIC-01). Pin de Copihue sin cambios (v0.45.47). Un archivo
fuente nuevo, `src/kernel/copihue/acpi.lap` (31 `.lap` versionados en
`src/kernel/copihue`), importado después de `apic.lap` y en
`COPIHUE_KERNEL_SRC`; cambios en `kernel.lap`, `shell.lap`,
`src/bootloader/stage2.lap` y `src/uefi/loader.lap`. docs/acpi.md.

- Bootinfo de 32 bytes en el físico `0x81C0` (entre el E820 y la etapa 2):
  magic `"LPBI"`, versión 1, RSDP (u64), GUID (20 ACPI 2.0, 10 ACPI 1.0, 0) y
  firmware (1 BIOS, 2 UEFI). La etapa 2 lo escribe con RSDP 0; el cargador
  UEFI, tras `ExitBootServices`, con el RSDP de la ConfigurationTable.
- UEFI: `efi_cfg_find` busca el GUID `8868e871-e4f1-11d3-bc22-0080c73c8881`
  y, de respaldo, `eb9d2d30-2d88-11d3-9a16-0090273fc14d`; imprime
  `uefi: acpi rsdp=0x0f77e014 guid=acpi20` en QEMU/OVMF con `-m 256`.
- BIOS: `"RSD PTR "` alineado a 16 en el primer KiB de la EBDA (`0x40E`) y en
  `0xE0000..0xFFFFF`; en QEMU/SeaBIOS está en `0x000f52e0` (ROM), rev 0.
- Mapeo por una ventana de 32 páginas en `0x3FFC0000` (CR3 `0x1000`, solo
  lectura, NX, sin usuario), vacía después del arranque.
- Validación: firma y checksum de 20 bytes del RSDP; con rev >= 2, `length
  >= 36` y checksum extendido; RSDT/XSDT y MADT con firma, `36 <= length <=
  64 KiB` y suma de todos los bytes 0 mod 256; raíz con entradas enteras y no
  nulas; MADT `>= 44` y subentradas con `length >= 2`, dentro de la tabla y
  `>= 8/12/10` para los tipos 0/1/2. Estados distintos: `notfound`,
  `checksum`, `length`, `map`, `nomadt`, `signature`, `entry`, `noroot`,
  `nullptr`, `bootinfo`, con la estructura (`where`).
- MADT: `lapic_addr`, `PCAT_COMPAT`, hasta 16 CPUs (`acpi_id`, `apic_id`,
  enabled, online-capable), 4 I/O APIC y 16 ISO; el total y lo guardado salen
  por separado. En QEMU: `lapic=0xfee00000`, I/O APIC 0 en `0xfec00000` con
  GSI base 0, 5 ISO (IRQ 0 -> GSI 2, 5, 9, 10 y 11 con flags `0xd`).
- Shell: `acpi` (permitido con zonas en segundo plano; `acpi <algo>` da
  `acpi fail 1 args`) y `acpitest` (27 casos de tablas corruptas por el mismo
  parser y re-parseo de las reales). Línea de arranque `acpi: ok src=...`.
- Prueba: `tests/qemu_acpi01_test.sh` (`make qemu-acpi01-test`, en `make
  qemu-test`), 10 `ok` por BIOS `-smp 1`, 10 por BIOS `-smp 2` y 10 por UEFI
  `-smp 2`, y `PASS qemu_acpi01_test (BIOS -smp 1, BIOS -smp 2 y UEFI -smp
  2)`. Contra una imagen de `25745ba` falla (salida 1) en el primer paso (sin
  línea `acpi:` al arrancar): docs/acpi01-vs-base-25745ba.log y
  docs/acpi01-vs-acpi-01.log. `make qemu-test` completo (BIOS y UEFI con OVMF
  de Homebrew, `/usr/sbin` en el PATH): **526 `ok`**, 13 `PASS:`, `PASS
  qemu_apic01_test (BIOS y UEFI)` y `PASS qemu_acpi01_test (...)`, 0 `FAIL`,
  0 `SKIP`, salida 0.
  `kernel.bin` 1197170 B (antes 1174770), `.bss` 1186424 B (antes 1182328),
  fin de imagen `0x646a78` (antes `0x63fa78`), `stage2.bin` 2566 B (antes
  2490), `boot.bin` 512 B, `loader.bin` 8506 B (antes 7368),
  `lapageriaos.img` 4198912 B.

FS-06, `fs send -i` y `fs recv` incremental de snapshots al estilo de `zfs
send -i`, desde `eb7e8c8` (PR 101, FS-05; Copihue v0.45.47, sin cambiar el
pin). docs/fs.md, «Send y recv incremental (FS-06)».

- `fs_incr.lap` (archivo nuevo, importado después de `fs_send.lap`;
  `Makefile` `COPIHUE_KERNEL_SRC` y `kernel.lap`): `fs send -i <base> <snap>
  <ruta>` recorre a la vez la base y el snapshot y arma un árbol de
  operaciones (`D` directorio parchado, `=` sin cambios, `-`, `M`, `+`, `T`)
  con las entradas en el orden del snapshot; un directorio con otro inodo y
  sin cambios se rebobina a `=`. `fs recv` reconoce el flujo por los flags,
  resuelve la base por el nombre de la cabecera, compara su huella y valida
  cada operación contra la base antes de asignar un bloque; después escribe
  solo los nodos nuevos y los directorios parchados sobre una copia COW de la
  base (cada `=` reusa su inodo) y publica en un solo `fs_commit`; un error a
  mitad de camino llama a `fs_reload`, sin huérfanos.
- Flujo `LFS5` versión 1 con flags 2: cabecera de 60 bytes (la de FS-05 hasta
  el byte 35, nombre, generación y huella de la base, CRC32 de los bytes
  0..55), las operaciones y el CRC32 IEEE de punta a punta. La huella es el
  CRC32 del payload entero de `fs send <base>`, calculada recorriendo el árbol
  sin armarlo (`sr_fp`); `fs huella <snap>` la imprime.
- Códigos nuevos: 73 base inexistente, 74 huella de la base distinta, 75
  operaciones malformadas, 76 CRC de la cabecera incremental, 77 nombre de la
  base. El flujo entero y sus códigos no cambian (`fs send` sin `-i` da los
  mismos bytes; `tests/qemu_fs05_test.sh` sin cambios).
- `fs_send.lap`: `sr_serialize` se parte en `sr_file` y `sr_tree` (los usa
  `+`/`T`), la escritura del flujo en `sr_out`; `sr_check` elige la cabecera
  por los flags; `fs reseal` rehace el CRC de la cabecera incremental.
- `shell.lap`: `fs send -i`, `fs huella` (también con zonas en segundo plano,
  bajo `LK_FS`), `fs huella fail` y los motivos 73 a 77; una línea más en
  `help`.
- `tests/qemu_fs06_test.sh` (`make qemu-fs06-test`, en `make qemu-test`): `+`,
  `M`, `-` y `T`; 298 bytes contra 20777 del flujo entero; 20 bloques nuevos
  contra 73; diff 0 y huella igual; corrupción, truncado, operaciones malas,
  base inexistente y con otra huella, cada uno con su código y sin publicar;
  dos arranques. Falla contra `eb7e8c8` (`fs send -i` da `fs send fail 50
  argumentos`).
- Tamaños: `boot.bin` 512 bytes, `stage2.bin` 2490, `kernel.bin` 1182700
  (antes 1170125), `.bss` 1182328 (antes 1178232), fin de imagen 0x641a78
  (antes 0x63da78; tope 0x800000).

APIC-01, Local APIC (xAPIC) y timer del LAPIC calibrado, desde `981dad0`
(PR 99, ZONA-SVC-01). Pin de Copihue sin cambios (v0.45.47). Un archivo
fuente nuevo, `src/kernel/copihue/apic.lap` (30 `.lap` en
`src/kernel/copihue`), importado después de `idt.lap` y en
`COPIHUE_KERNEL_SRC`; cambios en `idt.lap`, `kernel.lap` y `shell.lap`.
docs/apic.md.

- Detección: CPUID hoja 1 EDX bit 9 e IA32_APIC_BASE (MSR 0x1B, `rdmsr` de 64
  bits): bit 11 habilitado, bit 10 x2APIC (no se usa), base en los bits
  12..51. En QEMU, BIOS y UEFI: MSR `0xfee00900`, base `0xfee00000`.
- Mapeo: la página de la base en las tablas base (CR3 `0x1000`) en
  `LAPIC_VA = 0x3FFFF000`, flags `0x1B | NX` (PWT y PCD, sin bit de usuario).
  El PML4 de un proceso no la tiene: el manejador del timer conmuta a CR3
  `0x1000` para el EOI y vuelve (como `net_cr3_in` del e1000).
- IDT de 48 a 256 entradas (`limit` 4095); 0..47 intactas. Vector 0x40
  (`irq_lapic_timer`: `lapic_ticks`, `lapic_user`, `lapic_cr3sw` y EOI) y 0xFF
  (`irq_lapic_spurious`: `lapic_spurious`, sin EOI).
- Habilitado: SVR = `0x1ff`, TPR 0, LINT0 ExtINT y LINT1 NMI (virtual wire:
  el 8259 sigue entregando PIT, teclado, red y disco). Calibración contra 10
  ticks del PIT con divisor 16 y el LVT enmascarado; `init_cnt` = cuentas por
  10 ms (~620000 en QEMU). Timer periódico: LVT `0x00020040`.
- El PIT (IRQ0, vector 32) y el 8259 no cambian: el planificador sigue en el
  PIT. Sin LAPIC el kernel sigue y `lapic_state` dice por qué, una causa por
  valor: `nocpu`, `disabled`, `x2apic`, `nomap`, `badver`, `nocal`.
- Shell: `apic` (estado, base, MSR, APIC ID, versión, max LVT, SVR, LVT
  timer, `init_cnt`, `cal_elapsed`, `lapic_ticks`, `spurious`, `user`,
  `cr3sw`, `pit_ticks`), permitido con zonas en segundo plano; `apic <algo>`
  da `apic fail 1 args`. `irqs` agrega `lapic_ticks <n>`.
- Makefile: `.PHONY` tenía dos pares de nombres pegados
  (`qemu-testqemu-shell-test`, `qemu-vm-testmkaxe-test`); quedan separados, y
  entra `qemu-apic01-test`.
- Prueba: `tests/qemu_apic01_test.sh` (`make qemu-apic01-test`, en `make
  qemu-test`), 9 `ok` por BIOS y 9 por UEFI (OVMF) y `PASS qemu_apic01_test
  (BIOS y UEFI)`. Contra una imagen de `981dad0` falla (salida 1) en el
  primer paso (sin línea `apic:` al arrancar): docs/apic01-vs-base-981dad0.log
  y docs/apic01-vs-apic-01.log. `make qemu-test` completo (BIOS y UEFI con
  OVMF de Homebrew, `tcpdump` en el PATH): **472 `ok`**, 13 `PASS:` y `PASS
  qemu_apic01_test (BIOS y UEFI)`, 0 `FAIL`, 0 `SKIP`, salida 0 (una corrida
  anterior sin `/usr/sbin` en el PATH se cortó en `qemu_zoneip_test` con
  `FAIL: falta tcpdump`, de entorno; hasta ahí 339 `ok`).
  `kernel.bin` 1141225 B (antes 1140676), `.bss` 1145464 B (antes 1141368),
  fin de imagen `0x62ea78` (antes `0x62da78`), `stage2.bin` 2490 B,
  `boot.bin` 512 B, `lapageriaos.img` 4198912 B.

FS-05, `fs send` y `fs recv` de snapshots con verificación de integridad al
estilo de ZFS, desde `676a757` (PR 98, PIN47; Copihue v0.45.47, sin cambiar
el pin). docs/fs.md, «Send y recv (FS-05)».

- `fs_send.lap` (archivo nuevo, importado después de `fs.lap`; `Makefile`
  `COPIHUE_KERNEL_SRC` y `kernel.lap`): `fs send <snap> <ruta>` arma en
  `fs_big` el árbol entero del snapshot en preorden (pila de 32 niveles, una
  sola tabla de directorio, cada bloque leído con su CRC) y lo escribe con
  `fs_write` en un commit. `fs recv <ruta> <snap>` lee el flujo y lo valida
  entero antes de asignar un bloque (cabecera, versión, largo, CRC de punta a
  punta, estructura, bloques necesarios contra libres); después escribe el
  árbol de abajo hacia arriba en bloques libres y publica el snapshot en un
  solo `fs_commit`. Un error a mitad de camino llama a `fs_reload`: nada se
  publica y no queda nada huérfano.
- Flujo `LFS5` versión 1: cabecera de 40 bytes (magic, versión, flags, cuenta
  de registros, largo del payload, generación y nombre del origen, CRC32 de la
  cabecera), registros `tipo, largo del nombre, nombre, u32` (tamaño y bytes de
  un archivo; cantidad de entradas de un directorio y sus hijos) y un CRC32
  IEEE final de todo lo anterior. Hasta 73728 bytes (un archivo FS v2), 1024
  nodos y 32 niveles.
- Códigos `fs send|recv fail <n> <motivo>`, uno por causa: 50 argumentos, 51
  y 52 origen, 53 a 56 ruta (inválida, inexistente, directorio, por archivo),
  57 a 59 destino (existe, reservado, nombre), 60 magia, 61 versión, 62
  truncado, 63 malformado, 64 CRC, 65 sin espacio, 66 demasiado grande, 67
  tabla de snapshots llena, 68 sin fs, 69 demasiado profundo, 70 directorio
  lleno, 71 cuota de zona, 72 falla inyectada; 5, 8 y 1..4 los de siempre.
- `fs.lap`: el campo `zero` (offset 20) de la entrada de snapshot pasa a
  flags; bit 0 = recibido. `fs diff` contra un snapshot recibido compara por
  contenido (bloque a bloque, con CRC) un archivo con otro inodo y el mismo
  tamaño (`df_same`); entre snapshots locales sigue por inodo o tamaño.
  `fs_alloc` acepta una falla inyectada (`fs_fault`, solo `fs rvfault`).
- `shell.lap`: `fs send`, `fs recv` (también con zonas en segundo plano, bajo
  `LK_FS`), `fs snap` sin argumentos lista la tabla (`origen=local|recv`), y
  las herramientas de prueba `fs poke`, `fs trunc`, `fs reseal` y `fs
  rvfault`.
- `tests/qemu_fs05_test.sh`, `make qemu-fs05-test` (16 `ok`), también en
  `make qemu-test`: 460 `ok`, 0 `FAIL`, 0 `SKIP` con BIOS y UEFI.
- Tamaños: `stage2.bin` 2490 B (igual); `kernel.bin` 1132033 → 1149194 B (2245
  sectores), `.bss` 1140584 → 1177448 B, fin de imagen `0x62b768` → `0x638768`.

ZONA-SVC-01, manifiestos multiprograma por zona (hasta 4 servicios), desde
`ac40323` (PR 95, SMF-01). Pin de Copihue sin cambios (v0.45.44). Ningún
archivo fuente nuevo (los mismos 29 `.lap` en `src/kernel/copihue`), ningún
`import` ni programa de usuario nuevo; el código va en `zman.lap`, `zone.lap`,
`zpersist.lap` y `shell.lap`. docs/zonas.md («Varios servicios por zona
(ZONA-SVC-01)»).

- Por zona (`zone.lap`): `zone_nsvc` (servicios declarados: 1 en una zona de
  un programa, 0 sin manifiesto), `zone_sx` (los extra 1..3, `ZoneStr`) y
  `zone_spid` (pid de cada servicio en el último arranque). El servicio 0
  sigue siendo `zone_prog` (`program=`). `ZONE_MAX_SVC` = 4.
- Manifiesto de `zone create`: `service=<prog>`, la única clave repetible
  (`zm_sx_add`), con las reglas de `program=` (`zm_prog_ok`, 47); repetido o
  igual al `program=` (antes o después en el archivo) 93; un cuarto extra 92.
- `zone svc add|del|list <zona> [prog]` (`zm_svc_cmd`, solo la global,
  permitido con zonas en segundo plano bajo `LK_ZONE`). Códigos nuevos, uno
  por hecho: 90 `servicios-de-la-global`, 91 `servicios-en-marcha` (running o
  con procesos: no se muta en caliente), 92 `servicios-llenos`, 93
  `servicio-duplicado`, 94 `servicio-inexistente`, 95 `servicio-unico` (no se
  deja una zona sin programa), 96 `servicios-sobre-procs`, 97
  `svc-subcomando-invalido`; además 30, 50 y 47 de siempre. -90..-97 no
  chocan con ningún otro centinela (-98, -99 y -101 son de la red).
- Arranque (`zm_svc_build`): `zone boot` en primer plano (servicio 0 en la
  ranura 0) y `bg`, `autoboot`, la syscall 32 op 1 y el reinicio de SMF-01
  arman todos los servicios, cada uno en su ranura, leyendo y armando uno por
  uno; con zonas en segundo plano o desde la syscall, con IF en 0 hasta tener
  todos. 96 si son más que `procs=` (antes de armar nada), 66 sin ranuras; si
  falla uno (51..55) se retiran los ya armados y la zona queda como estaba
  (`last_exit` incluido). Con más de un servicio, `zone boot bg <z> pid=<p0>
  svcs=<n> pids=...` y, en primer plano, `zone boot <z> svcs=<n> pids=...`;
  con uno, las líneas de siempre. `zone halt`, el fin de la zona y el
  reinicio ya trataban a todos los procesos de la zona.
- `zone stat` agrega ` svcs=<n> vivos=<m>` y `zone show`/`zone save` las
  líneas `service=`, solo con más de un servicio.
- Persistencia: `service=<prog>` opcional y repetible al final de
  `/etc/zonas/<n>` (después de `max_restarts`), dentro del CRC, solo con más
  de un servicio: un manifiesto de un programa sale byte a byte igual.
  `zp_parse` lee estricto: 47, 93, 92 y 73 (fuera de orden).
- Prueba: `tests/qemu_zonasvc01_test.sh` (`make qemu-zonasvc01-test`, en
  `make qemu-test`), 10 `ok` y `PASS:`, dos arranques sobre el mismo disco,
  con gasta, hola, zpget, falla y copias con `fs cp`. Contra una imagen de
  `ac40323` falla (salida 1) en el primer `zone svc` (`zone fail 11`).
  `make qemu-test` completo con UEFI: **446 `ok`**, 13 `PASS:`, 0 `FAIL`, 0
  `SKIP`, salida 0 (una corrida anterior se cortó en
  `qemu_shellpreempt_test` (b), de temporización; sola pasó 3 de 3).
  `kernel.bin` 1038052 B (antes 1033505), `.bss` 1141240 B (antes
  1140456), fin de imagen `0x6149f8` (antes `0x6136e8`), `stage2.bin` 2521 B,
  `boot.bin` 512 B.

HTTP-03, httpd concurrente con `accept()` + `fork()`, desde `8707278` (PR 97,
RED-05; pin de Copihue v0.45.44, sin cambiarlo). docs/red.md «HTTP-03: httpd
concurrente con `accept()` + `fork()`».

- `src/user/httpd.lap`: tras `accept`, `fork`. El hijo cierra el escuchador
  heredado, atiende la petición entera (el mismo `serve` de siempre: `/`,
  `/estado`, `/zonas`, `/fs`, `/www`, 400/403/404/500/501/503, `GET` y `HEAD`),
  cierra la conexión y sale con 0 si contestó o 1 si no hubo petición (el par
  cerró o venció el plazo). El padre cierra su referencia a la conexión
  (RED-05) y vuelve a `accept`: un cliente lento ya no detiene a los demás.
- Cosecha sin bloquear: antes de cada fork, con hijos vivos, cede la CPU una
  vez (4) y recoge con `wait(-1, 1)`; con hijos vivos, `accept` usa plazos de
  100 ticks y recoge en cada vencimiento. Al terminar por inactividad (60 s,
  como antes) o por un error de `accept`, espera a todos los hijos antes de
  `httpd fin peticiones=N`. `peticiones` (de `/estado` y de `httpd fin`)
  cuenta las respuestas de los hijos por su código de salida.
- Tope de 4 hijos vivos (`HKIDS`): 1 + 4 referencias al escuchador de las 6 de
  `SOCK_REFMAX`, 1 + 4 ranuras de las 8 de `NPROC`, 6 de los 8 TCB. Con el
  tope, el padre espera a un hijo (`wait(-1, 0)`) antes de aceptar otra.
- Si `fork` falla (-1, -40, -41, -42, -43, -45), `httpd fork <código> en
  linea` y la conexión se atiende en el propio proceso; con -1 no lo vuelve a
  intentar. Sin la 31 en la máscara (sonda `wait(-1, 1)` al arrancar: -60 sí,
  -1 no) nunca hace fork: `httpd modo en-linea wait=-1` y el mismo
  `accept(lfd, 6000)` de antes. Las zonas de las pruebas viejas siguen así.
- Líneas nuevas: `httpd modo fork tope=4` / `httpd modo en-linea wait=<r>` al
  arrancar, `httpd hijos fork=F recogidos=R vivos=0 max=M mudos=U muertos=K
  en-linea=L forkfail=E` antes de `httpd fin` (en modo fork o si un fork
  falló), `httpd hijo pid=P muerto code=C` por un hijo muerto por excepción.
  `httpd fin peticiones=N` no cambia.
- `kernel.lap`: `kmain` llama a `tcp_reset()` después de `zone_init`. La
  `.bss` dejaba `tc_own` = 0 en los 8 TCB libres y `net socks` daba `bad=8` en
  un arranque limpio (y en los TCB nunca usados, después).
- `tests/qemu_http03_test.sh` (`make qemu-http03-test`, también en `make
  qemu-test`): cliente lento contra un cliente concurrente (`/`, `/zonas`,
  `/hola.txt`), ráfaga de 6 `curl`, rutas malas 400/403/404/501, `/estado` sin
  fuga de marcos, cero zombis y cero fugas al salir (`ps`, `net socks`, `fork
  cow`, `lock`, `tcp stat`), httpd con fork en una zona en segundo plano
  (mirada desde el shell después de la ráfaga) y la degradación en línea con
  `procs=1` (-43). Contra `8707278` falla en (a).
- `tests/qemu_http_test.sh` pasa sin cambios: `exit ... freed=14` (13 antes:
  el texto de httpd pasa de 4 a 5 páginas) y la memoria de `/estado` cuadra
  con 34 páginas de resto (26 antes: más las 8 del hijo que contesta).
PIN47, pin de Copihue v0.45.44 → v0.45.47 (`2fe96b5`), desde `5237a0a`
(PR 94, ZONA-NET-01). Salta v0.45.45 y v0.45.46. El árbol compila sin
errores con v0.45.47; no hizo falta cambiar código del kernel.

- v0.45.45 (hallazgos 167 a 173): en bits 16/32 `cpuid()`, `inl()`,
  `rdmsr()` y `read_cr0()`..`read_cr4()` son `u32` (168). El
  `(cpuid(0x80000000) as u32) < 0x80000001` de PIN44 en `stage2.lap:277` ya
  no hace falta: se quita el cast (`cpuid(0x80000000) < 0x80000001`) y
  `stage2.bin` sale idéntico byte a byte con y sin él (`jae`). Las demás reglas
  (literales de 32 bits, `i64` que toma un `u32`, escritura angosta del
  acumulador) no alcanzan al árbol.
- v0.45.46 (174 a 176): en bits 16/32 una operación de literales es el
  literal de su valor. En `stage2.lap:278` `1 << 29` pasa de un `shl` en
  ejecución a `mov eax, 536870912`: `stage2.bin` 2521 → 2490 B. En 64 bits
  `rdmsr()` es `u64` (176): los usos del kernel (`nx.lap`, `usermode.lap`) son
  `&`, `|` y `wrmsr`, con el mismo código.
- v0.45.47 (177 a 180): sin tope de 64 archivos ni de nombres `mod__item`
  (el kernel son 29 archivos, `kernel.lap` y 28 `import`, lejos del tope;
  `user_imgs.lap` sigue agrupado en un solo archivo como hasta ahora). En 64 bits `read_cr0()`..`read_cr4()` son `u64` (179): cambia una
  instrucción, `sar` → `shr` en `cr3_root` (`paging.lap:81`,
  `(read_cr3() >> 12) << 12`), 1 byte de `kernel.bin`; CR3 no tiene bits
  altos al leerlo, el valor es el mismo. Los demás usos de `read_cr2()`/
  `read_cr3()` (`hh.lap`, `idt.lap`, `nx.lap`, `net.lap`, `sched.lap`,
  `shell.lap`, `vm.lap`, `usermode.lap`) se guardan en `i64`, se pasan, se
  comparan con `==`/`!=` o se reescriben con `write_cr3`: mismo código.
- `boot.bin`, el cargador UEFI (`loader.bin`, `BOOTX64.EFI`) y todos los
  `.axe`, `.sizes` y `*_img.lap` de usuario son idénticos byte a byte a los de
  `5237a0a` con v0.45.44. `kernel.bin` sigue en 1015723 B, `.bss` 1137345 B y
  fin de imagen `0x60da6c`.

RED-05, sockets heredados en fork() con conteo de referencias, desde `5237a0a`
(PR 94, ZONA-NET-01; pin de Copihue v0.45.44, sin cambiarlo). docs/red.md
«Sockets heredados en fork (RED-05)».

- `udp_ref[8]` (`udp.lap`) y `tc_ref[8]` (`tcp.lap`): cuántos fd (de
  `udp_fdmap` / `tcp_fdmap`, las tablas por proceso que ya había) apuntan a cada
  socket. `bind`, `listen`, `accept` y `connect` dejan 1 (`tcp_attach`).
- `sys_fork` (`fork.lap`): el hijo hereda cada fd UDP y TCP del padre con el
  mismo número y el mismo socket, y suma una referencia (`udp_fork_dup`,
  `tcp_fork_dup`; un connect a medias no se hereda). Antes el hijo nacía sin
  sockets.
- `close` (15, 22) y `release_proc` (exit, fallo, `proc_kill`, `zone halt`,
  tope de CPU) quitan solo la referencia de ese proceso; el socket se cierra de
  verdad (puerto libre y cola al pool; FIN, RST o el escuchador con su cola) con
  la última. `exec` no toca los fd.
- Tope `SOCK_REFMAX` = 6 por socket (`net.lap`): fork da -45 (`FORK_E_SOCK`,
  nuevo) y deshace lo que había sumado; `release_proc` del hijo cubre una falla
  posterior. Ningún socket queda con una referencia de más.
- Despertar: un datagrama o un evento de TCB pasa a listos a todos los dueños
  dormidos de ese socket (antes solo a `udp_owner` / `tc_own`).
- Zonas: la entrega exige que todos los dueños sean de la zona de la IP del
  socket (`udp_zone_ok`, `tcp_zone_ok`, sobre `net_sock_zone_ok`); `recv` (14,
  21) y `accept` (18) dan -99 si la IP del socket no es la de la zona del que
  llama, como `send`.
- `fork` (29) toma también `LK_NET` (`lk_sys_mask`).
- `net socks`: `udp used refs fds bad`, `tcp held refs fds orphan bad`, `max`,
  `dup`, `unref`, `forkfail` (también con zonas en segundo plano). `net plant`
  escribe los programas de la prueba (`LK_FS`).
- `udp test` y `tcp test` (`tcp test ref ok`): referencias sin dispositivo.
- Programas `rsrv`, `rudp`, `rciclo`, `rzona` y `rsalta` (`src/user/`, AXE2, en
  `user_imgs.lap`).
- `tests/qemu_red05_test.sh` (`make qemu-red05-test`, también en `make
  qemu-test`): servidor accept + fork con clientes seguidos y a la vez, UDP
  compartido, 24 ciclos sin fugas (close, salida, #PF, exec), el tope con
  reversión, accept + fork en una zona con IP exclusiva, un socket heredado que
  no cruza de zona y el origen en el pcap. Contra `5237a0a` falla.

SMF-01, supervisión y reinicio automático de zonas al estilo de Solaris SMF,
desde `a2e7f80` (PR 92, FS-04). Pin de Copihue sin cambios (v0.45.44).
`kernel.lap` sigue con 62 `import` (63 archivos fuente, tope 64): ningún
`*_img.lap` ni programa de usuario nuevo; el código va en `zman.lap`,
`zone.lap`, `zpersist.lap`, `sched.lap`, `keyboard.lap` y `shell.lap`.
docs/zonas.md («Supervisión y reinicio (SMF-01)»).

- Estado nuevo `maintenance` (`ZS_MAINT` = 6), por `zm_set_st` (deja
  `zone-state`, sonda 20). Por zona: política de reinicio (`never` por
  defecto, `on-failure`, `always`), `max_restarts` (0..64, 3 por defecto),
  `restarts`, `last_exit` y la marca de `zone halt` manual.
- Cuando se va el último proceso de una zona running (`zm_last_gone`) se
  anota `last_exit` (el exit, 256 + vector por un fallo, 300 cputot, 301
  `zone halt`, 302 `proc_kill`; `release_proc` lo pasa en `zone_rel_code`).
  Si la política lo pide (`always`, u `on-failure` con `last_exit` ≠ 0) y
  `restarts < max_restarts`, suma un reinicio y lo deja pendiente; si no
  quedan, `maintenance`. `zone halt` nunca reinicia; cpu-stopped tampoco.
- El reinicio se hace desde un punto seguro, nunca desde la IRQ ni la
  syscall: en primer plano, el mismo `zone boot` vuelve a correr la zona al
  volver `sched_go`; en segundo plano, el shell esperando una tecla
  (`kbd_getc` → `zm_restart_poll`, con `LK_FS` y `LK_ZONE` como un comando),
  que el PIT despierta aunque nadie teclee. Cada reinicio imprime `zone
  restart <nombre> <n>/<max> last_exit=<c>`; si el programa ya no se puede
  armar, `zone restart <nombre> fail <n> ...` y `maintenance`.
- Comandos (solo la zona global; permitidos con zonas en segundo plano):
  `zone policy <nombre> [never|on-failure|always [max]]`, `zone clear
  <nombre>` (de `maintenance` a `defined`, `restarts=0`) y `zone stat
  <nombre>`. `zone ls` muestra `restart=` y `restarts=` en toda zona con
  manifiesto; `zone list`, solo si la zona se aparta de lo de siempre (las
  líneas que miran las pruebas viejas no cambian).
- Un código por hecho (regla `sshhole`): 30 zona inexistente, 50 global o sin
  manifiesto, 86 `politica-invalida`, 87 `max-restarts-invalido`, 88
  `zona-en-mantenimiento` (`zone boot` y -88 en la syscall 32), 89
  `zona-no-en-mantenimiento` (`zone clear`).
- Persistencia: `restart=` y `max_restarts=` opcionales en `/etc/zonas/<n>`
  (y en el manifiesto de `zone create`), después de `dquota`, solo si no son
  los de por defecto: los manifiestos de antes cargan con never y 3 y una zona
  sin supervisión se guarda byte a byte igual.
- Prueba: `tests/qemu_smf01_test.sh` (`make qemu-smf01-test`, en `make
  qemu-test`), 7 `ok`, dos arranques sobre el mismo disco, con falla, hola,
  zpget y gasta. Falla contra una imagen de `a2e7f80` (`zone fail 11` en el
  primer `zone policy`). `make qemu-test` completo con UEFI: **400 `ok`**, 0
  `FAIL`, 0 `SKIP`. `kernel.bin` 909077 B (antes 900096), `.bss` 1072001 B
  (antes 1071617), fin de imagen `0x5e3a96` (antes `0x5e1601`), `stage2.bin`
  2521 B.
- Arreglo de CI (`tests/stage2_big_test.sh`: «la memoria en 0x610000 no
  coincide con el archivo»). No era la etapa 2. El fin de imagen se calculaba
  como `kernel.bin` + la suma de los `res*` de la `.bss`, pero `nasm -f bin`
  alinea el inicio de la `.bss` a 4096 y el `align 4096, resb 1` de
  `kstk_area` agrega hasta 4095 bytes. Con `kernel.bin` de 1024595 B el fin
  calculado era `0x60FE94` y `__bss_end` real `0x610EE8` (mapa de nasm). La
  prueba comparaba desde `0x610000` y los 3816 bytes de
  `0x610000..0x610EE7` (`.bss` del kernel, en cero) diferían del relleno
  aleatorio; de `0x610EE8` en adelante todo coincidía. En `main` el fin real
  (`0x60DD68`) quedaba 664 B bajo `0x610000` por suerte. Nuevo
  `scripts/kimage_end.sh`: inicio y fin reales de la `.bss` con las
  alineaciones de nasm, y error ante una línea de `.bss` desconocida. Lo usan
  el chequeo de `make` (que ahora imprime `bss N at 0x..., image end 0x...`),
  `stage2_big_test.sh` (parte 1 desde `0x620000`, 30 trozos de 64 KiB;
  partes 2 y 3 sin cambios) y `qemu_bigkernel_test.sh`, cuyas tolerancias de
  8 KiB pasan a ser igualdades con el `nx map` del kernel en ejecución.

ZONA-NET-01, IP exclusiva por zona y aislamiento de la red por zona, desde
`6a709f4` (PR 86, COW-01; pin de Copihue v0.45.44, sin cambiarlo).
docs/zonas.md «IP exclusiva con zone ip» y docs/red.md «IP exclusiva por zona
(ZONA-NET-01)».

- `zone ip <nombre> [a.b.c.d|off]` (`zm_ip_cmd`, `zman.lap`; solo la zona
  global, con `LK_ZONE | LK_NET` y permitido con zonas en segundo plano):
  muestra (`zone ip <n> ip=<a.b.c.d|-> local=<a.b.c.d|->`), pone o quita la IP
  exclusiva `zone_ip[z]` de una zona que ya existe, con manifiesto o sin él.
  El valor pasa por `zm_ip` (60 `ip-mal-formada`, 62 `ip-reservada`, 61
  `ip-duplicada`; la IP propia no cuenta como repetida). Códigos nuevos: 84
  `zona-en-marcha` (running o con procesos: no se cambia en caliente) y 85
  `ip-de-la-global`; además 30 zona inexistente y 63 por un argumento de más.
  81..83 quedan sin usar (-80..-83 son de `mem_stat`).
- `zone_local_ip`: la IP exclusiva manda siempre; una zona sin manifiesto sin
  ella sigue en la de la global (igual que antes). `net_ip_live`: la IP de una
  zona sin manifiesto está viva mientras la zona exista con las syscalls de
  red (`zone_has_net`); la de una zona con manifiesto, solo en `running`.
- `net_sock_zone_ok` (`net.lap`): segundo candado en `udp_rx`, en
  `tcp_rx_main` (conexión y escuchador) y en `send` de UDP (13) y TCP (20, -99
  nuevo): el socket tiene que ser de un proceso cuya zona tiene esa IP local.
  Los negados suman `net ip drop=`.
- `zone_ip_set` y `tcp_drop_lip`: al dejar una IP se sueltan los TCB huérfanos
  atados a ella. `zone destroy` pasa por ahí.
- `net stat` agrega `net ip 0 global 10.0.2.15 viva=1`, una línea `net ip <id>
  <nombre> <a.b.c.d> viva=<0|1>` por zona con IP exclusiva y `net ip drop=<n>`.
  `zone ls` agrega ` ip=<a.b.c.d>` al final de una zona con IP exclusiva;
  `zone list` la muestra también en zonas sin manifiesto.
- `zp_parse`: la línea `ip=` de un manifiesto guardado puede faltar (carga sin
  IP exclusiva); `zone save` la sigue escribiendo siempre.
- `udp kbind <puerto>`, `udp kq` y `udp kclose`: un socket UDP del kernel en
  `10.0.2.15` (dueño `UDP_K1`), para que la global escuche un puerto a la vez
  que las zonas en segundo plano.
- Programa `zeco` (`src/user/zeco.lap`, AXE2, en `user_imgs.lap`; `zone eco`
  lo escribe): eco UDP en el 7777 que antepone la etiqueta de la zona.
- `tests/qemu_zonanet01_test.sh` (`make qemu-zonanet01-test`, también en `make
  qemu-test`): códigos, dos zonas y la global en el mismo puerto UDP, ARP y
  origen en el pcap, zona sin manifiesto, `zone halt`, `zone save` + reinicio
  real, manifiesto sin `ip=`, `off`. Contra `6a709f4` falla
  (`docs/zonanet01-vs-base-6a709f4.log`).

COW-01, copia en escritura en fork, desde `41128de` (PR 84, DTRACE-01; pin de
Copihue v0.45.34, sin cambiarlo). docs/exec.md «Copia en escritura (COW-01)»
y docs/zonas.md «Cuota».

- `pmm.lap`: referencias por marco en la `.bss` (`pmm_ref`, `[u8; 32768]`,
  sin asignación): 1 al entregar, `pmm_ref_inc` y `pmm_unref(pa, &left)`; el
  marco vuelve al pool solo con 0. Tope `PMM_REF_MAX` = 255 con
  `PMM_E_REFMAX` (8), sin vuelta; `free_page` de un marco compartido da
  `PMM_E_SHARED` (7) y no lo toca; un `pmm_unref` de más es `PMM_E_DOUBLE`.
  `pmm_zone` guarda la zona que pagó cada marco y es la que recupera la página
  al liberarlo (antes se descontaba de la `charge_zone` del momento).
  `pmm edge` prueba los bordes nuevos (`ref-*`).
- `fork_page` (`fork.lap`) comparte cada hoja de usuario en vez de copiarla:
  referencia más, `track` en el hijo y, si era escribible (o ya COW), RW = 0 y
  `PTE_COW` (bit 9, `0x200`) en el hijo y en el padre, con `invlpg` y recarga
  de CR3. fork cobra a la zona solo las tablas del hijo. Se quita `fork_buf`.
- `cow_fault` (`vm.lap`), primero en `exc14`: escritura presente a una hoja
  COW del proceso en curso, de anillo 3 o de anillo 0 (una syscall que escribe
  en el búfer del proceso). Con 1 referencia la hoja pasa a escribible; con
  más, marco nuevo cobrado a la zona, copia de 4 KiB, `proc_pages` actualizada
  y `pmm_unref` del viejo. Sin cuota o sin marcos: `cow deny pid= va= why=`
  y muere solo el que escribe (`256 + 14`).
- `release_proc` y la imagen vieja de `exec` sueltan referencias
  (`pmm_unref`). `exit ... freed=` cuenta las páginas soltadas.
- Syscall 35 `mem_stat(sel, va)` (marcos libres, compartidos, contadores COW,
  referencias del marco de `va`), solo para la zona global: `MSTAT_E_DENIED`
  (-80) antes de la máscara, con `zone-deny` b 6; `MSTAT_E_SEL` (-81),
  `MSTAT_E_NOTMAPPED` (-82), `MSTAT_E_NOFRAME` (-83). `fork cow` en el shell.
  `zona.lap` (ztest) espera -80 para la 33 en su barrido.
- Programas `cow` y `cowq` (AXE2, `fork plant`) y `tests/qemu_cow_test.sh`
  (`make qemu-cow-test`, también en `make qemu-test`): sin duplicar marcos
  hasta escribir, aislamiento en las dos direcciones, cuota de la zona al
  copiar, fork múltiple y anidado, 0 marcos fugados.
- Tamaños, con Copihue v0.45.34 (`41128de` → COW-01): `kernel.bin` 811573 →
  857158 B, `.bss` 1050673 → 1116209 B (+65536: `pmm_ref` y `pmm_zone`;
  `cow_buf` reemplaza a `fork_buf`), fin de imagen `0x5c6a66` → `0x5e1c77`
  (tope `0x800000`), `stage2.bin` 2521 B sin cambio. `cow` 3993 B de texto
  (AXE2, 3 páginas), `zona` 3759 → 3819 B de código.
- `tests/qemu_cow_test.sh` contra `41128de`: falla (`fork plant` no escribe
  `cow` ni `cowq`; no hay syscall 33 ni `fork cow`). `make qemu-test`
  completo: **332 `ok`** (las 325 que registra DTRACE-01 y las 7 de `qemu_cow_test.sh`), ningún `FAIL` ni
  `SKIP`, UEFI incluido.

OBS-02, historial del shell y `top`, desde `693709f` (Copihue v0.45.44, sin
cambios de pin). Un anillo fijo de 16 líneas en la `.bss` guarda cada línea
no vacía distinta de la anterior; `history` las lista numeradas y `history
clear` lo vacía. `keyboard.lap` traduce `E0 48` / `E0 50` (flechas arriba y
abajo) a los códigos internos `0x81` / `0x82` (`KBD_UP`, `KBD_DOWN`); los
break y las demás teclas extendidas se siguen descartando. En `read_line` las
flechas reemplazan la línea (pantalla y búfer) por la entrada anterior o
siguiente; abajo desde la más nueva la deja vacía. `uptime` nuevo. `top`
imprime ticks, tiempo, marcos libres/total (`pmm_total`, nuevo en
`pmm.lap`), zonas vivas y `running` y procesos vivos, una fila por zona
(estado, procesos, páginas/cuota, cuota de disco) y una por proceso (pid,
zona, estado, ticks), copiados con IF = 0 bajo `LK_ZONE`. `history`,
`uptime` y `top` entran en `bg_cmd_ok`. Errores propios:
`history fail 1 subcomando-desconocido`, `history fail 2 sobra-argumento`,
`top fail 1 sobra-argumento`, `uptime fail 1 sobra-argumento`. Ningún
`import` ni `*_img.lap` nuevo (62 `import`). Prueba nueva
`tests/qemu_obs02_test.sh` (`make qemu-obs02-test`, en `make qemu-test`):
falla contra la imagen de `693709f` (`unknown command: history`) y pasa en
`obs-02`. `kernel.bin` 953350 → 958164 B, `.bss` 1071809 → 1073857 B, fin de
imagen `0x5ee6c7` → `0x5f0195`; `stage2.bin` sigue en 2521 B.
`make qemu-test` completo, UEFI incluido: **412 `ok`**, 0 `FAIL`, 0 `SKIP`, salida 0. Tres corridas anteriores se cortaron en pruebas que dependen de tiempos con la máquina cargada (load ~13-16): dos en `qemu_dtrace2_test` r4 (`kbd_lost` +9 y +12, esperaba +13) y una en `qemu_shellpreempt_test` (b); las dos pasaron solas (dtrace2 5 de 5, shellpreempt entera) y la cuarta batería completa dio 412 `ok`.
Detalle en `docs/trace.md` («Historial y `top` (OBS-02)»).

PIN44, pin de Copihue v0.45.34 → v0.45.44 (`6763074`), desde `44cfa71`.
Salta v0.45.35 a v0.45.43. v0.45.44 corrige la regla del acumulador en
funciones naked (hallazgos 163 a 166: `lodsb()`, `int(n)` y `popfd()`), que
en v0.45.40 a v0.45.42 daba 6 errores en `boot.lap` y `stage2.lap`. Con
v0.45.44 queda un solo rechazo, el del hallazgo 159 de v0.45.43: en bits 16
`cpuid(0x80000000) < 0x80000001` (`stage2.lap:276`) compara con signo contra
un literal de 2^31 o más. Se escribe `(cpuid(0x80000000) as u32) < 0x80000001`,
que compara sin signo. `boot.bin`, el cargador UEFI (`loader.bin`) y los
`.axe` y `*_img.lap` de usuario son idénticos byte a byte a los de `44cfa71`
con v0.45.34. `stage2.bin` sigue en 2521 B y cambia 1 byte: `jnl` (0x7D) pasa
a `jnc` (0x73) en esa comparación. `kernel.bin` sigue en 878676 B, `.bss`
1071225 B y fin de imagen `0x5dc0cd`, y cambia 1 byte: en el comando `cr3`
de `shell.lap` (`(pml4[0] >> 12) << 12`, `pml4` es `*u64`) el `sar` pasa a
`shr`. `kernel.asm` y `loader.asm` cambian además la línea
`; Generated by Copihue ...`. `make qemu-test` completo: **362 `ok`**, ningún
`FAIL`, ningún `SKIP`, UEFI incluido. Una corrida anterior se cortó en
`qemu_burst_test` (`[cola] fdrop +0, esperaba +2`); ese caso pasó 3 de 3 al
repetirlo solo y la batería completa siguiente dio 362 `ok`.

PIN34, pin de Copihue v0.45.29 → v0.45.34 (`bd1650a`), desde `a718acf`.
Salta v0.45.30 a v0.45.33 (la subida se empezó apuntando a v0.45.33 y, con la
v0.45.34 publicada antes de abrir el PR, el pin quedó directo en v0.45.34).
v0.45.30 a v0.45.34 endurecen R3 (enums guardados en campos de campos,
elementos, a través de punteros a locales, parámetros puntero, campos
puntero, slices y globales, y por índice variable), el escape del marco
(hallazgo 24: `main` llamada o con `&main`, `thread_spawn`, `interrupt fn` y
funciones `naked`, también cuando un `asm` o `label_addr` carga su dirección),
la copia de structs al guardar por puntero (hallazgo 120) y el ensamblador
nativo (hallazgos 115 y 116); `--flat` y `--freestanding` emiten ahora
`default abs` explícito. El árbol compila sin cambios de código: ningún
`.lap` de `src/`, `tests/` ni `scripts/` usa `enum`. `boot.bin`,
`stage2.bin`, `kernel.bin`, `lapageriaos.img`, el cargador UEFI y los 30
`.axe` son idénticos byte a byte a los de `a718acf`; los `-S` solo cambian la
línea `; Generated by Copihue ...` y, en `--flat` y `--freestanding`, agregan
`default abs`. `make qemu-test` completo: **307 `ok`**, ningún `FAIL`, UEFI
incluido. `kernel.bin` 744613 B, `.bss` 997753 B, fin de imagen `0x5a961e`,
`stage2.bin` 2521 B: iguales a `a718acf`.

## 0.8
FS-04, `fs cp`, `fs mv` atómico copy-on-write y `fs rm -r` seguro en FS v2,
desde `9e47e80` (PR 90, ZONA-QUOTA-01). Pin de Copihue sin cambios
(v0.45.34). Formato del disco sin cambios (`AFS1` v2, `AINO`, snapshots);
`kernel.lap` sigue con 62 `import` (ningún `*_img.lap` nuevo): todo el código
va en `fs.lap` y `shell.lap`. docs/fs.md («Copiar y mover (FS-04)», «Borrado
recursivo»).

- `fs cp <origen> <destino>` (`fs_cp`): copia un archivo regular, con bloques
  directos o con indirecto (hasta 72 KiB), leyendo cada bloque con su CRC y
  escribiendo bloques e inodo nuevos en un solo commit. Un destino archivo se
  reemplaza (el viejo lo libera `fs_gc` si nadie más lo usa); el origen y los
  snapshots no se tocan y la copia no comparte bloques con el origen.
- `fs mv <origen> <destino>` (`fs_mv`): mueve o renombra un archivo o un
  directorio con todo lo de abajo, también entre directorios distintos, sin
  copiar datos. `fs_publish` se parte en `fs_climb` (sube la cadena de
  directorios hasta una raíz nueva en memoria) + `fs_gc` + `fs_commit`; `fs
  mv` sube dos veces (sacar el origen, poner el destino) y publica **un solo
  superbloque**: o se ve el movimiento entero o nada. Pisa solo un archivo con
  otro archivo o un directorio vacío con otro directorio.
- Un código por causa (regla `sshhole`), `fs cp|mv fail <código> <motivo>`:
  11 argumentos; 21/22/23 origen `/`, `/zonas[/<nombre>]`, componente vacío,
  `.` o `..`; 31/32/33 lo mismo para el destino; 30/40 nombre que el fs no
  acepta en origen/destino; 7 origen inexistente; 41 padre del destino
  inexistente; 42 camino del destino por un archivo; 34/35 `cp` de un
  directorio / sobre un directorio; 36/37 `mv` archivo sobre directorio /
  directorio sobre archivo; 14 directorio no vacío; 38 directorio dentro de sí
  mismo o de su subárbol; 43 directorio con 64 entradas; 44 cuota de zona; 6
  disco lleno. Todo se valida antes de asignar: un rechazo o un disco lleno no
  publica (generación y scrub iguales, sin bloques filtrados).
- Cuota de zona (ZONA-QUOTA-01): `fs cp` y `fs mv` hacia `/zonas/<nombre>/...`
  de una zona con `dquota` cuentan antes de asignar (44 si no cabe).
- `fs rm -r`: revisado sin cambios de código; ya cumple (guarda 21/22/23 sin
  tocar el disco, 7 inexistente, un commit, liberación por alcanzabilidad con
  la pila fija `fs_stk` de `.bss`). Documentado en docs/fs.md.
- Shell: `fs cp` y `fs mv` entran en `bg_cmd_ok` (bajo `LK_FS`, como `fs
  write` y `fs rm`); `help` los nombra.
- Prueba: `tests/qemu_fs04_test.sh` (`make qemu-fs04-test`, en `make
  qemu-test`), 12 `ok`: cp chico y de 14 KiB con indirecto (CRC, independencia,
  snapshots), mv de archivo y de directorio entre subdirectorios (un commit,
  leído del `data.img`), rechazos, directorio lleno, disco lleno, rm -r con
  snapshot (libera exactamente 6, snapshot intacto) y cuota de zona.
  `make qemu-test` completo con UEFI: **393 `ok`**, 0 `FAIL`, 0 `SKIP`.
  `kernel.bin` 900096 B, `.bss` 1071617 B, fin de imagen `0x5e1601`, `stage2.bin`
  2521 B.

ZONA-QUOTA-01, cuota de bloques en disco por zona (estilo `zfs set quota`),
desde `44cfa71` (PR 88, FS-03 con ZONA-PERSIST-01). Pin de Copihue sin cambios
(v0.45.34). Formato del disco de FS v2 sin cambios; `kernel.lap` sigue con 62
`import` (ningún `*_img.lap` nuevo). docs/zonas.md («Cuota de disco»),
docs/fs.md («Cuota de disco por zona»).

- `zone_dquota` en la tabla de zonas (0 = sin tope). `zone dquota <nombre>
  <bloques>` (0..1024) y `zone dquota <nombre>` (`usados=<u> cuota=<q|->`),
  solo desde la zona global. Códigos: 30, 50 (la global), 80
  `dquota-invalida` (nuevo), 58.
- Syscall 6 de una zona con cuota: antes de asignar un bloque calcula el uso
  de `/zonas/<nombre>` (`fs_tree_blocks`, la cuenta de `fs stat`) y el
  crecimiento de la escritura (`fs_write_delta`: archivo nuevo menos el que
  reemplaza, más un bloque si el directorio crece). Si pasa: **-122
  `ZONE_E_DQUOTA`** (código nuevo, distinto de -42 páginas, -13 ruta, -7
  inexistente y los de E/S del fs), suma `niega` y deja `zone-deny` con `a` =
  6 y **`b` = 6**; el archivo anterior y el disco no cambian. Una escritura que
  no crece pasa siempre. La zona global no está sujeta.
- Manifiestos: clave `dquota=<1..1024>` en `zone create`; en `/etc/zonas`,
  línea opcional `dquota=` después de `autoboot` (dentro del CRC), escrita
  solo si hay cuota: un manifiesto de antes carga sin cuota y uno sin cuota se
  guarda byte a byte igual que antes. Valor malo: 80; una clave extra o
  repetida sigue siendo 73.
- Visibilidad: ` dquota=<q>` al final de `zone ls` y ` cuota=<q>` en `fs stat
  zona <nombre> bloques=<n>` (solo con cuota); `zone show` y `zone save` con
  `dquota=<q>`.
- `src/user/fsw.lap` gana el modo `q` (`modo` = `q<s><nombre>`: escribe y
  relee un archivo de 48 bytes); los modos `n` y `w` no cambian.
- Prueba: `tests/qemu_zquota_test.sh` (`make qemu-zquota-test`, en `make
  qemu-test`), 11 `ok`, dos arranques de QEMU sobre el mismo disco.
  `make qemu-test` completo con UEFI: **373 `ok`**, 0 `FAIL`, 0 `SKIP`.
  `kernel.bin` 891172 B, `.bss` 1071297 B, fin de imagen `0x5df1e5`,
  `stage2.bin` 2521 B.

HTTP-02, archivos estáticos de `/www` y observabilidad en vivo (`/zonas`,
`/fs`) en httpd, desde `a33aacb` (PR 89, RED-04). Pin de Copihue sin cambios
(v0.45.34). Ningún `import` ni `*_img.lap` nuevo (`kernel.lap` sigue con 62
`import`). docs/red.md, «HTTP-02».

- httpd: `GET`/`HEAD /` sirve `/www/index.html` si existe (si no, la página
  de siempre); `/<ruta>` sirve `/www/<ruta>` (`text/html` para `.html` y
  `.htm`, `text/css`, el resto `text/plain`), de a 4096 bytes. `/estado`,
  `/zonas` y `/fs` se enrutan antes que `/www`: un archivo con ese nombre no
  los tapa.
- Validación estricta antes de tocar el FS (`ruta_ok`): solo letras ASCII,
  cifras, `-`, `_`, `.` y `/`; sin nombres vacíos, sin nombres que empiecen
  con `.`, hasta 15 bytes por nombre y 63 en total, sin consulta. El kernel la
  vuelve a validar (`www_rel_ok`).
- Códigos distintos (`sshhole`): 400 ruta mala, 403 directorio o fuera de
  permiso, 404 no existe, 500 error de disco (CRC) o código inesperado, 503
  `/fs` sin FS v2. Nunca 200 fuera de `/www`.
- Syscall 33 `www_read(buf, max, off) -> (bytes, tamaño)`: `/www/<ruta>` en
  la global, `/zonas/<nombre>/www/<ruta>` en una zona; códigos -5, -7, -13,
  -14, -19, -20, -21, -22. En una zona es un bit más de la máscara: `zone
  create` no lo da; un manifiesto lo pide con `syscalls=...,33`.
- Syscall 34 `obs(tipo, buf, max)`: registros de las zonas vivas (tipo 1) y
  resumen del superbloque vivo del FS v2 (tipo 2: bloques total/usados/
  libres, snapshots). Solo la zona global (ningún manifiesto la puede pedir).
- Las dos toman `LK_FS | LK_ZONE` al entrar (`lk_sys_mask`), como la 6 y la 7.
- httpd crece de 4 a 7 páginas (cuerpo de 2048, trozo de archivo de 4096).
  `qemu_http_test.sh` pasa sin cambios (`freed=13`).
- `tests/qemu_http02_test.sh` (`make qemu-http02-test`, en `make qemu-test`
  después de `qemu_http_test.sh`): index y archivos exactos, `/zonas` y `/fs`
  contra `zone ls` y `fs stat`, 404/403/500, 26 rutas malas con 400 y sin
  fuga, zona sin la 33 y zona con manifiesto que la pide. Falla contra
  `a33aacb` en (a).
- `make qemu-test` completo con UEFI (OVMF_CODE): **378 `ok`**, 0 `FAIL`,
  0 `SKIP`. `kernel.bin` 936310 B, `.bss` 1071449 B, fin de imagen
  `0x5ea2cf`, `stage2.bin` 2521 B (en `a33aacb`: 883056 B, 1071257 B,
  `0x5dd209`, 2521 B).

RED-04, candado fino durmiente `LK_NET` para la red concurrente, desde
`1e23eeb` (PR 87, ZONA-PERSIST-01). Pin de Copihue sin cambios (v0.45.34).
Sin syscalls nuevas. docs/red.md, «Candado LK_NET», y docs/zonas.md,
«Candados y shell apropiable».

- `lock.lap`: cuarto candado durmiente `LK_NET` (la tabla de sockets UDP, los
  TCB de TCP, `net_on`, `net_gw` y los contadores de `net|udp|tcp stat`).
  Orden estricto documentado: `LK_FS`, `LK_ZONE`, `LK_NET`, `LK_CON` (CON
  siempre último, por línea en `putc`); tomar uno de menor rango que otro ya
  tomado suma `desorden` (fuera de `lock hold|run`, que anida a propósito).
  Ninguna IRQ (e1000, PIT, teclado) lo toma: los anillos RX/TX y el búfer de
  envío siguen con `irq_save` sin esperar.
- Syscalls 12..15 y 17..22 toman `LK_NET` al entrar (`lk_sys_mask`); la 14
  también `LK_CON` (`udp block`); la 16 nada. Las que duermen (recv, accept,
  connect, send con plazo) lo sueltan al ceder la CPU o al dormir con
  `sti; hlt` y lo retoman al volver a ejecutar el syscall; un proceso que
  muere o se retira lo suelta en `release_proc`.
- Shell: `net`, `udp` y `tcp` toman `LK_NET` (`udp|tcp plant`, `LK_FS`);
  `zone halt` y `zone destroy`, `LK_ZONE | LK_NET`. Comandos nuevos `net ping`
  y `net arp` (con el chip prendido; sueltan `LK_NET` mientras esperan la
  respuesta: `lk_shell_pause`/`lk_shell_unpause`), con `ok ticks=`,
  `fail off`, `fail tx`, `fail csum` y `fail tmo` distintos. `net stat` suma
  `net live arp arpok ping pingok`.
- Con zonas en segundo plano pasan ahora `net ping`, `net arp`, `udp plant` y
  `tcp plant` (además de los `stat`). Siguen exclusivos (`shell busy`) `net`,
  `net up`, `net down`, `net hold`, `udp test`, `tcp test` y `tcp fault`:
  reinician o apagan el e1000 compartido, borran los sockets de todos o
  pierden segmentos de todas las zonas.
- `lock` (formato nuevo, en el orden de los candados): `lock fs= zone= net=
  con= parks fs= zone= net= con= ... bug= desorden= pausas= ...`; `lock
  hold|run net`. `tests/qemu_shellpreempt_test.sh` sigue el formato nuevo.
- `tests/qemu_red04_test.sh` (`make qemu-red04-test`, en `make qemu-test`):
  dos zonas con httpd en segundo plano y tráfico del host; ping, arp, stat y
  `rep` de red sin `shell busy`; exclusivos; `lock hold net` con esperas;
  retirar una zona que espera `LK_NET`; un zred que espera `LK_NET` y sale con
  exit; cierre con todo libre, `net live`, `trace count` y pcap. Falla contra
  `1e23eeb` (`net ping` da `shell busy`).
- `make qemu-test` completo con UEFI: **360 `ok`**, 0 `FAIL`, 0 `SKIP`.
  `kernel.bin` 874677 B, `.bss` 1064865 B, fin de imagen `0x5d9856`,
  `stage2.bin` 2521 B.

FS-03 (diff, snap del, stat), desde `1c51d93` (PR 85, DTRACE-02; pin de
Copihue v0.45.34, sin cambiarlo). Sin cambios en el formato del disco (v2,
`AFS1`, `AINO`, 8 snapshots). docs/fs.md («Diff», «Uso»).

- **`fs diff <A> [B]`**, estilo `zfs diff`: `+`, `-`, `M` (otro inodo o
  tamaño) y `T` (archivo <-> directorio) por ruta completa; `(sin cambios)` y
  `fs diff ok cambios=N`. Sin `B`, o con `live`, contra el árbol vivo.
  Recorre los dos árboles sin asignar memoria (pila de 32 niveles y dos tablas
  de 2 KiB en `.bss`) y no baja a dos directorios con el mismo inodo. Códigos
  distintos: 11 argumentos, 16 sin snapshot A, 17 sin snapshot B, 18 más de
  32 niveles; 8 también para un ciclo de directorios. Corre con zonas en
  segundo plano (`bg_cmd_ok`, bajo `LK_FS`).
- **`fs snap del <nombre>`**: lo mismo que `fs snap rm` (que no cambia),
  con 11 si falta el nombre o sobra algo. `del` y `live` quedan reservados
  como `rm`: no se pueden usar de nombre de snapshot (11).
- **`fs stat`** sin ruta: `total`, `usados`, `libres`, `snaps`; `vivo`,
  `solo_snaps`, `sistema`, `huerfanos`; y una línea por zona de `/zonas` con
  sus bloques. Cierra siempre: `usados + libres = total`, `usados = sistema +
  vivo + solo_snaps + huerfanos`, scrub = `2 + vivo + solo_snaps`. 8 si el
  barrido encuentra algo roto. `fs stat <ruta>` no cambia.
- Prueba: `tests/qemu_fs03_test.sh` (`make qemu-fs03-test`, en `make
  qemu-test`), 10 `ok`; `make qemu-test` completo: **349 `ok`**, 0 FAIL, 0 SKIP, UEFI incluido. `kernel.bin` 853080 B, `.bss` 1069073 B, fin de imagen `0x5d5469`, `stage2.bin` 2521 B. `tests/qemu_shellpreempt_test.sh` suma `fs diff`,
  `fs stat` y `fs snap del` (negado) con una zona en segundo plano.

ZONA-PERSIST-01, persistencia de manifiestos de zonas entre reinicios, desde
`41128de` (PR 84, DTRACE-01). Pin de Copihue sin cambios (v0.45.34). Formato
del disco de FS v2 sin cambios. docs/zonas.md, «Persistencia de manifiestos».

- `src/kernel/copihue/zpersist.lap`: un manifiesto guardado es un archivo
  normal en `/etc/zonas/<nombre>` (entra en `fs snap`/`rollback`/`scrub`),
  fuera de toda raíz de zona: una zona no lee ni cambia el suyo ni el de otra
  (syscalls 6 y 7: -13 con ruta absoluta o `..`, -7 con ruta relativa, que cae
  en su raíz). `base=` en `/etc`, `/etc/zonas` o debajo: 77
  `base-protegida`.
- Formato versionado de texto: `lzm=1`, después `name`, `program`, `mem`,
  `procs`, `cpu`, `cputot`, `syscalls`, `ip` y `autoboot`, todos obligatorios
  y en ese orden, y `crc=<8 hex>` (CRC-32 de blk.lap) al final. Lectura
  estricta con un código por hecho: inexistente 68, E/S 69, sin cabecera 70,
  versión desconocida 71, truncado 72, corrupto 73, nombre distinto del
  archivo 74, directorio 75, no escrito 76, sin FS v2 78, autoboot inválido
  79. Cada campo pasa por las pruebas de `zone create` (`zm_value`): una
  syscall prohibida (23, 24, 9, 27, 32...) da 49 aunque el CRC sea bueno.
- Shell (solo zona global): `zone save`, `zone unsave`, `zone load` (no
  repite las definidas; un manifiesto malo no corta los demás ni crea nada),
  `zone autoboot <nombre> on|off`, `zone disk` y `zone show`. `zone destroy`
  deja el manifiesto guardado (la zona vuelve con `zone load` o al arrancar);
  `zone unsave` no toca la zona en memoria.
- Al arrancar, antes del prompt: si el disco tiene FS v2 con `/etc/zonas`, el
  kernel carga las zonas guardadas y arranca en segundo plano las de
  `autoboot=1`. Sin disco o sin FS v2 no imprime nada y deja el backend de
  bloques sin elegir; el sondeo no imprime `ahci dbg` (`blk_quiet`) y mira el
  esclavo IDE con una sola lectura (`ata_present`) para no esperar 60 s sin él.
- `zm_create` separa `zm_fill` (lo comparte la carga); `zm_ip` puede no contar
  la zona misma (`zm_ipskip`) al releer su manifiesto.
- Programa de prueba `src/user/zpget.lap` (`zone pget`) y
  `tests/qemu_zpersist_test.sh` (`make qemu-zpersist-test`, en `make
  qemu-test`): tres arranques de QEMU sobre el mismo disco.
- `make qemu-test` completo con UEFI: **338 `ok`**, 0 `FAIL`, 0 `SKIP`.
  `kernel.bin` 837169 B, `.bss` 1052825 B, fin de imagen `0x5cd6ca`, `stage2.bin`
  2521 B.
DTRACE-02, agregaciones en vivo del trazador y diagnóstico de la entrada
perdida (`vesion`), desde `41128de` (PR 84, DTRACE-01; pin de Copihue
v0.45.34, sin cambiarlo). docs/trace.md. Sin syscalls nuevas: la 23 gana las
ops 9 y 10.

- **`vesion`** (`verify-full-qemu-2.log`, `FAIL 'version' -> 'Copihue'`): no
  era del kernel. La entrada viene por PS/2 (`sendkey` del monitor de QEMU;
  COM1 es solo salida, `-serial file:`, y el kernel no lee su RX). La corrida
  mala tuvo `kbd_irqs 161` contra 163 de todas las buenas: faltan el make y el
  break de una tecla, nunca hubo IRQ1 para la `r`. Justo en los casos del
  shell, el socat de `mon()` imprimió `E connect(... mon.sock): Connection
  refused`: el monitor atiende a un cliente por vez y, con la máquina cargada,
  el socat siguiente llegó antes de que QEMU cerrara el anterior; `mon()`
  ignoraba el error y el `sendkey r` se perdió en el anfitrión. Reproducido con
  dos emisores contra un monitor: 35 de 300 connect rechazados con el mismo
  mensaje. Arreglo: `tests/qemu_mon.sh`, un `mon()` compartido por las 23
  pruebas que reintenta solo un connect rechazado (QEMU no leyó nada: no
  duplica la tecla) y hace fallar la prueba con cualquier otro error.
- Teclado: `kbd_push` con la cola de 128 llena tiraba la tecla sin rastro;
  ahora suma `kbd_lost`, y `kbd_chars` cuenta las que entraron. `irqs` imprime
  `kbd_irqs`, `kbd_chars` y `kbd_lost`.
- Agregaciones en la `.bss`, escritas en `trace_hit_z` con el mismo
  `trace_lock`, solo con eventos grabados (sonda elegida, maestro y filtro):
  por sonda (21), por zona (8), matriz (sonda, zona), `sys-enter` por (syscall,
  zona) y un histograma log2 de 24 cubos de la latencia de syscalls (delta de
  `rdtsc` entre `sys-enter` y `sys-exit` por ranura de proceso, con bandera
  `valid` explícita y el par exigiendo mismo pid, nr y generación; sin pareja
  suma `unmatched`).
- Shell: `trace agg`, `trace agg hist`, `trace agg clear`. `trace clear`
  vacía solo el anillo; `trace agg clear` solo las agregaciones.
- Syscall 23: op 9 lee una celda (clases 0..5), op 10 vacía las
  agregaciones; -70 desde otra zona, -22, -71, -72 y -73 (`TRACE_E_EMPTY`,
  min/max sin datos) cada uno con su significado.
- `src/user/dag.lap` (AXE2, `trace plant`): ops 9 y 10 desde una zona (-70) y
  desde la global (bordes, foto, vaciado).
- `tests/qemu_dtrace2_test.sh` (`make qemu-dtrace2-test`, en `make
  qemu-test`): agregaciones contra el anillo celda por celda, histograma contra
  el dump cubo por cubo, clear de cada lado, maestro, filtros, -70 desde una
  zona, ráfaga y tecleo anticipado por PS/2 sin caracteres perdidos y un
  desborde de la cola contado. Contra `41128de` falla (55 fallas); aquí pasa
  (`docs/dtrace2-vs-base-41128de.log`, `docs/dtrace2-vs-dtrace-02.log`).
- `traza ptr` usa la op 11 como op desconocida de la 23 (la 9 es ahora de las
  agregaciones).
- `make clean && make qemu-test` completo, UEFI incluido: **339 `ok`**, 0
  `FAIL`, 0 `SKIP` (los 325 de DTRACE-01 + 14 de `qemu_dtrace2_test.sh`).
  `kernel.bin` 844701 B (+33128), `.bss` 1062681 B (+12008), fin de imagen
  `0x5d1ab6` (tope `0x800000`), `stage2.bin` 2521 B.

DTRACE-01, primera etapa de observabilidad estilo DTrace sobre el trazador de
OB-01, desde `a718acf` y rebasada sobre `e585e50` (PR 83, SHELL-PREEMPT; pin
de Copihue v0.45.34, sin cambiarlo). docs/trace.md. Sin segundo anillo ni
syscalls nuevas: se extienden la 23 y la 24.

- Anillo de 1024 registros (`TR_RING`, antes 64) en la `.bss`, sin
  asignación; el registro número `s` va en la ranura `s & 1023`. `tr_lost`
  (que sumaba dos cosas) se parte en `dropped` (pisados por desborde) y
  `nested` (perdidos por anidamiento); `rec` cuenta los grabados. `trace
  dump` copia de a 32 con el anillo tomado: el lector nunca ve un registro a
  medio escribir.
- Interruptor maestro (`trace on` / `trace off` sin sonda) combinado con la
  sonda elegida en el mismo `tr_en[id]`: una sonda apagada sigue siendo un solo
  chequeo. Sonda nueva 20 `zone-state` (create, boot, exited, halt,
  cpu-stopped, destroy) por `zm_set_st`. `switch` guarda el pid y la zona del
  que entra (antes `a`/`b` eran los dos pid) y también los pasos shell ↔
  proceso con zonas en segundo plano (incluidos los de SHELL-PREEMPT: una
  syscall que espera un candado del shell y un proceso que muere mientras el
  shell tiene candados).
- Filtros en el kernel antes de grabar, por zona, pid y tipos de sonda, cada
  uno con su bandera (zona 0 y pid 0 son filtros válidos, distintos de «sin
  filtro»); lo descartado suma `filtered` y no ocupa lugar.
- Shell: `trace stat`, `trace filter [off|zone <n>|pid <n>|ev <s,s,...>]`,
  `trace dump [n]` estricto (0, negativo o no numérico: `trace fail -22
  argumento`). Errores `trace fail <código> <nombre>`.
- Syscalls 23 y 24 solo para la zona global: `zone_gate` niega las dos a toda
  otra zona con `TRACE_E_DENIED` (-70), antes de la máscara, con `zone-deny`
  b 5. **Cambio de semántica**: una zona ya no lee ni sus propios eventos (en
  OB-01 leía los suyos y la negación era -1). `zone trace` se quitó y un
  manifiesto no puede pedir 23 ni 24. Códigos nuevos `TRACE_E_NOZONE` (-71) y
  `TRACE_E_NOPROBE` (-72). Ops nuevas de la 23: 6 maestro, 7 filtro, 8
  estado; op 3 da `usados | (dropped << 16)` (antes `<< 8`).
- Programa nuevo `dtz` (AXE2, `trace plant`) y prueba
  `tests/qemu_dtrace_test.sh` (`make qemu-dtrace-test`, también en `make
  qemu-test`). Se adaptaron `qemu_iso_test.sh` y `par.lap` (-70 en vez de -1 y
  de la lectura propia), `zona.lap` (ztest: 23 y 24 dan -70 en su barrido de
  syscalls), `qemu_axe2_test.sh` (el ataque de punteros con la 23
  op 5 corre en la global), `qemu_trace_test.sh` (21 sondas, `traza zone`
  da -70) y el lazo de desborde de `qemu_shell_test.sh` (el anillo tarda
  10,24 s en llenarse con `pit`).
- Tamaños, con Copihue v0.45.34 (`e585e50` → DTRACE-01): `kernel.bin`
  782539 → 811573 B, `.bss` 998521 → 1050673 B, fin de imagen `0x5b2d44` →
  `0x5c6a66` (tope `0x800000`), `stage2.bin` 2521 B sin cambio. `traza`
  3927 B de código (tope 4080), `par` 3911 → 3629 B, `zona` 3680 → 3759 B,
  `dtz` 4144 B (AXE2, 2 páginas).
- `tests/qemu_dtrace_test.sh` contra `e585e50`: 84 fallas en todas las
  secciones. `make qemu-test` completo: **325 `ok`** (316 de
  `e585e50` y 9 nuevas), ningún `FAIL`, UEFI incluido.

SHELL-PREEMPT, el shell se puede interrumpir por el PIT en comandos normales,
desde `a718acf` (PR 81, pin de Copihue v0.45.29). docs/zonas.md «Candados y
shell apropiable» y «Prueba de SHELL-PREEMPT».

- `lock.lap`: candados con dueño (libre, shell, ranura) para el fs y el disco
  (`LK_FS`), las tablas de zonas y procesos (`LK_ZONE`) y la línea de la
  consola (`LK_CON`). Una syscall los toma al entrar (`lk_sys_enter`); si el
  shell tiene uno, `lk_park` deja el marco para volver a ejecutarla (con rbp y
  r12..r15 del usuario) y le da la CPU al shell, sin espera activa. El shell
  los toma por comando y nunca espera; al soltar uno que alguien espera, cede
  la CPU (traspaso). Lo de un proceso que muere lo suelta `release_proc`.
- Una IRQ nunca toma un candado: el retiro por `cputot` y la muerte por un
  fallo de anillo 3 (estado `muere`) esperan a que todo esté libre.
- `putc`, `alloc_from` y `free_page` con IF = 0. La red ya iba con IF = 0.
- `bg_tick` saca al shell en cualquier punto con IF = 1 (se quita
  `shell_pre`). Con zonas en segundo plano también pasan `fs write`,
  `append`, `create`, `mkdir`, `rm`, `scrub`, `check`, `bigw`, `bigr`, y los
  comandos nuevos `rep`, `lock` y `disk rd`.
- Una línea de un proceso de más de 128 bytes ya no se parte en dos en
  segundo plano (`uline_cont`).
- `tests/qemu_shellpreempt_test.sh` (en `make qemu-test`) y los programas
  `fsw` y `falla` (AXE2). `qemu_bigkernel_test.sh` con relaciones exactas en
  vez de umbrales fijos.

PIN29, pin de Copihue v0.45.28 → v0.45.29 (`5fefc56`), desde `171a717`.
v0.45.29 vuelve error un enum que devuelve una llamada y queda guardado en un
local o en un campo de un struct local sin leerse en ningún camino antes de
sobrescribirse, quedar tapado o salir de su alcance (R3 por asignación), y
arregla el hallazgo 113 (un literal de arreglo sin tipo con `match` que ligan
campos guardaba los elementos en un desplazamiento leído de la tabla de
locales ya liberada del compilador). El árbol compila sin cambios de código:
ningún `.lap` de `src/`, `tests/` ni `scripts/` usa `enum`. Con las pruebas de
Copihue se comprobó que las dos reglas están en el compilador fijado:
`tests/errors/memfix_enum_dead_store.lap` da 14 errores con v0.45.29 y compila
con v0.45.28; el `-S` de `tests/lang/array_match_elems.lap` de v0.45.28 tiene
`[rbp8]` y `nasm` lo rechaza, el de v0.45.29 ensambla. `kernel.bin`,
`stage2.bin`, `boot.bin`, el cargador UEFI y los 27 `.axe` son idénticos byte
a byte a los de `171a717`; los `-S` solo cambian la línea `; Generated by
Copihue ...`. `make qemu-test` completo: **300 `ok`**, ningún `FAIL`, UEFI
incluido. `kernel.bin` 715405 B, `.bss` 468648 B, fin de imagen `0x521135`,
`stage2.bin` 2521 B: iguales a `171a717`.

SCHED, planificador apropiativo, desde `171a717` (PR 79, pin de Copihue
v0.45.28), rebasada sobre `0c9636e` (PR 80, pin de Copihue v0.45.29). docs/zonas.md «Planificador apropiativo» y
«Ranuras y pilas»; docs/exec.md.

- Con zonas en segundo plano, `irq_timer` llama a `bg_tick` (`sched.lap`): el
  PIT reparte la CPU por ronda entre las ranuras de proceso y el shell, con un
  quantum de `SCHED_Q` = 2 ticks. El marco de interrupción del shell (anillo 0,
  15 GPR y el marco de la CPU) queda en su pila (`shell_ksp`); el de un proceso
  en su pila de TSS.rsp0. Al entrar se cargan CR3, TSS.rsp0 y la pila de
  syscall. Un proceso se cambia solo en anillo 3; el shell, solo en sus
  ventanas (`bg_wait` desde `kbd_getc`, y `spin`): fuera de ellas tiene el
  kernel (fs, disco, consola, red, PMM). Se quitan `bg_step`, `bg_run`,
  `bg_pick` y `bg_preempt`. `cputot` y la cuota por ventana se cobran aunque el
  shell esté ocupado. Comandos nuevos, permitidos con zonas en segundo plano:
  `spin <ticks>` y `ps`.
- `NPROC` = 8 ranuras (antes 2). Las pilas de anillo 0 pasan de la RAM baja a
  `kstk_area` en la `.bss` (64 KiB por ranura, dos pilas de 32 KiB con guarda);
  `vm kguard` da `guards=24`. Ronda sobre N en `other_runnable`,
  `eligible_proc` y `udp_ready_other`. Pids de fork desde 9. Las tablas de fds
  de UDP y TCP pasan de 4 dueños a `NPROC + 2` (una ranura 4..7 daba -22 al
  abrir un socket), y los dueños de las autopruebas del kernel de 2 y 3 a
  `UDP_K0`/`UDP_K1` y `TCP_K0`/`TCP_K1`.
- Códigos: `FORK_E_NOSLOT` (-41) es la tabla llena (el mismo hecho que «la otra
  ranura»); `zone fail 54` queda solo para el tope de procesos de la zona;
  nuevos 66 `tabla-llena` (-66 en la syscall 32) y 67 `zonas-en-segundo-plano`
  (`zone boot` sin bg con zonas en bg); 64 y 65 sin usar. Clave `procs=1..8`
  del manifiesto (2 si falta).
- wait (31) sin `flags & 1` duerme aunque no haya otro proceso listo: otro
  proceso, el shell (con zonas en bg) o la tarea ociosa. -61 solo con
  `flags & 1`. `release_proc` despierta a un padre en wait.
- Pruebas: `tests/qemu_sched_test.sh` nueva (falla contra `171a717`);
  `qemu_fork_test.sh` llena la tabla con 6 zombis (`fork again err=-41 n=6`,
  `fork reaped=6`, hijo con pid >= 9); `qemu_zoneip_test.sh` (e) espera 67;
  `qemu_shell_test.sh` `vm kguard` con `guards=24`. Programas nuevos `gasta`,
  `ptab` y `wblk` (`fork plant`).

PIN28, pin de Copihue v0.45.27 → v0.45.28 (`0979d38`), desde `97379fc`.
v0.45.28 arregla el bug AXE2: con `--axe2`, un programa sin `.data` ni `.bss`
rellena la imagen con ceros hasta completar sus páginas de texto, así que la
cabecera dice imagen = texto (antes texto 4096 con imagen 1652 en `fwait`, 14
en el ejemplo mínimo) y `mkaxe.sh -a` y el kernel (`exec_hdr`) la rechazaban.
Se quitó el rodeo de `src/user/fwait.lap` (el global con valor
`let child: i64 = 0;`, que ponía una página de datos): el pid del hijo vuelve
a ser la variable local `c` de `fwait_main`. `fwait.axe` pasa de 4136 a 4128
bytes (AXE2 sin datos: cabecera 32 + 4096). El Makefile comprueba
`data=0 bss=0 text_bytes=4096 image=4096 memsize=4096` para `fwait`.
`tests/mkaxe_test.sh` valida `build/fwait.axe` (imagen = texto = 4096, relleno
en cero) y comprueba que el mismo AXE2 con la imagen sin rellenar (1652) sigue
rechazado. Falla antes y pasa después: con v0.45.27, `fwait` sin el rodeo no
se empaca (`mkaxe: build/fwait.axe: texto de 4096 con imagen de 1652`); con
una copia embebida sin validar, en QEMU `exec fwait` da `exec bad size`. Con
v0.45.28 carga y corre.
Con el pin solo (antes de quitar el rodeo) `kernel.bin`, `stage2.bin`,
`boot.bin` y los 26 `.axe` son idénticos byte a byte a los de v0.45.27.

Rebasada sobre `4a9a663` (main, PR 78 / ZONAS-IP). `make qemu-test` completo
sobre la rama rebasada: **300 `ok`** (298 de la base + 2 de `mkaxe_test.sh`
sobre `fwait`), ningún `FAIL`, UEFI incluido. `kernel.bin` 715405 B, `.bss`
468648 B, fin de imagen `0x521135`, `stage2.bin` 2521 B: iguales a `4a9a663`
(el kernel no es idéntico byte a byte: el `fwait` embebido pierde los 8 bytes
de datos del rodeo).

ZONAS-IP, una IP por zona (modelo shared-IP de Solaris) y `zone halt` desde
el shell con la zona en marcha. `ip=A.B.C.D` en el manifiesto: cuatro
octetos de 0 a 255 sin ceros a la izquierda, de 7 a 15 bytes. Códigos nuevos
60 `ip-mal-formada`, 61 `ip-duplicada` (la global `10.0.2.15` u otra zona) y
62 `ip-reservada` (0/8, 127/8, 224/4, 240/4, la puerta `10.0.2.2`), y 63
`modo-desconocido` (`zone boot <z> <algo>`). **El 48 `ip-no-soportada` queda
retirado**: ya no sale y no se reutiliza. `zone list` agrega `ip=`. Red: IP
locales vivas (`net_ip_live`: la global y la de cada zona `running`), ARP
por cada una con su IP de origen (una zona detenida no contesta), `net_ip`
descarta lo que no va a una, UDP y TCP entregan por (IP destino, puerto) y
lo que sale (también ICMP unreachable y RST) lleva la IP del socket en el
origen y en la pseudo-cabecera. `bind` (12) y `listen` (17) aceptan la IP
pedida en los bits 16..47 del argumento (0 = la de mi zona; antes esos bits
daban -22): otra da **-99**. Una zona con manifiesto sin `ip=` no tiene red:
**-101** en bind, listen y connect, distinto de -1 (negación) y -100 (red
apagada). Las zonas sin manifiesto con `zone net` siguen con la IP de la
global. `zone boot <nombre> bg` vuelve al prompt y la zona corre mientras el
shell espera teclas (el PIT devuelve el shell al llegar una tecla; un proceso
que duerme en recv/accept sin otro listo vuelve al shell en vez de hacer
`hlt` en la syscall); `zone halt` la detiene desde el shell; dos zonas a la
vez; `zone bg end` por zona y `zone bg fin mem=... antes=...` al final; con
zonas en segundo plano el shell solo deja pasar comandos que no arman
procesos (`shell busy`). httpd muestra el archivo `sitio` de su raíz.
Programa nuevo `zred` (`zone red`). Prueba nueva `tests/qemu_zoneip_test.sh`
(en `make qemu-test`), que cubre además 52, 53, 54 desde el shell, 57 y 58;
contra `7299fbb` da 105 líneas FAIL (92 comprobaciones). `qemu_zones_test.sh`
sigue la línea de `zone list` con `ip=` y pasa el borde de `ip` de 48 a 60.
`make qemu-test` 298 `ok` (286 + 12). `kernel.bin` 690507 → 715405 bytes;
`.bss` 468392 → 468648; fin de imagen `0x51aef3` → `0x521135`; `stage2.bin`
2521 sin cambio. Detalle en `docs/zonas.md`, `docs/red.md` y `RESUMEN.md`.

PIN27, pin de Copihue v0.45.26 → v0.45.27 (`f79e567`), desde `7299fbb`. El
árbol compila sin cambios de código. Las reglas nuevas de v0.45.27 sobre el
marco no alcanzan a este árbol:
- `asm(...)`: solo aparece en funciones `naked` (`src/user/regs.lap`,
  `src/uefi/loader.lap`, y `where` de `src/user/pag2.lap`), que no tienen
  marco propio. Ninguna `interrupt fn` ni `syscall fn` del kernel tiene
  `asm(...)`, ni lee `rbp` o `rsp`.
- `lgdt(&gdtr)` y `lidt(&idtr)`: son builtins del compilador, no
  `asm("...")`. `gdt_load` (`src/kernel/copihue/gdt.lap:120`) e `idt_init`
  (`src/kernel/copihue/idt.lap:418`) cargan un `DescPtr` local
  (`rbp-32`) y no tienen `asm(...)`.
- Las restas `&fin - &inicio` son de dos direcciones de globales (un número).
- Las llamadas por puntero a función son del cargador UEFI (`ms64 fn`,
  argumentos enteros); ninguna pasa un struct.

El `-S` del kernel, `boot`, `stage2`, el cargador UEFI y los 26 programas de
usuario es igual con v0.45.26 y v0.45.27 salvo la línea `; Generated by
Copihue`. `kernel.bin` (690507 B), `stage2.bin` (2521 B), `boot.bin`, el
cargador UEFI, los 26 `.axe` y `lapageriaos.img` son idénticos byte a byte.
`.bss` 468392 B, fin de imagen `0x51aef3`. `make qemu-test`: 286 `ok`, exit 0,
ningún `FAIL` (UEFI incluido).

PIN25, subida de v0.45.25 a v0.45.26 (`6dec2a9`) en el mismo PR. El árbol
compila sin cambios de código: ningún local pide más de 16 de alineación,
ningún `let` guarda un enum que nunca lee, ningún método devuelve un enum, y
las direcciones de `interrupt fn` y `syscall fn` se usan solo como número
(`set_gate`, `wrmsr`). El `-S` del kernel, `boot`, `stage2`, el cargador UEFI
y los programas de usuario es igual con v0.45.25 y v0.45.26 salvo la línea de
versión. Los `xmm`: v0.45.26 evita que una `syscall fn` o `interrupt fn`
escriba `xmm` en hosted `-O2`; en `--flat` no los escribía, y el kernel no
tiene ninguna instrucción `xmm`. No los pone en cero, así que anillo 3 recibe
sus propios `xmm` intactos: la prueba `regs` no se extiende a `xmm` (no hay
diferencia entre v0.45.25 y v0.45.26 que pueda fallar antes y pasar después).
Además el arranque no prende SSE (`CR4.OSFXSR`, bit 9): una instrucción `xmm`
en anillo 3 daría `#UD`.

PIN25, pin de Copihue v0.45.25 (`d187505`), desde v0.45.24. El árbol compila
sin cambios de código: ninguna llamada suelta que devuelva un enum, ninguna
sentencia que solo calcule un valor y ninguna dirección de función que
devuelva enum, struct o slice. En el código generado cambian dos cosas. (1)
Slots del marco en qwords enteros: en `gdt_load` y en `idt_init` el
`DescPtr` local (10 bytes) pasa de `rbp-26` a `rbp-32`; las dos funciones
escriben y leen el mismo struct por esa dirección y no hay otro local
después, así que el GDTR y el IDTR cargados son los mismos. (2) El epílogo de
`syscall fn` pone en cero `rbx`, `rsi`, `rdi`, `r8`, `r9` y `r10` antes de
`sysret`. `sys_user` devuelve dos valores, así que `rdx` no lo pone en cero el
compilador: lo pone el kernel, 0 salvo en wait, donde es el código o
`WAIT_NOCODE`. Prueba nueva `regs` (AXE1, `src/user/regs.lap`, lo escribe
`fork plant`): pone un centinela distinto en cada uno de esos registros, hace
las syscalls 28, 0, 32 (zone_ctl de ZONAS-01, con op desconocida: rax = -22) y wait(99, 1), y los imprime. `tests/qemu_fork_test.sh`
exige 0 en todos salvo `rax`, y en wait `(-62, -1)`. Contra v0.45.24:
`FAIL: regs t28: rsi volvió con 5f5f000000005f07 a anillo 3, no 0 (fuga de registros tras la syscall)`.

ZONAS-01, zonas tipo contenedor (estilo Solaris Zones). Manifiesto de texto,
`zone create`/`boot`/`halt`/`list`, raíz por zona, cuota de memoria, tope
total de CPU (`cputot`, estado `cpu-stopped`) y syscall 32 (`zone_ctl`,
`zctl`) para boot, halt y estado desde la zona global. `sys_user` devuelve
`(r, 0)` en la 32 (con el pin v0.45.24, `sys_user` es `-> (i64, i64)`; wait
sigue siendo la 31). Códigos propios -13 (`ZONE_E_ESCAPE`, ruta fuera de la
raíz) y -42 (`ZONE_E_QUOTA`); los de manifiesto y boot van del 30 al 59 con
nombre. `fs append` en el shell y `fs_clone_dir` (clon de directorio barato,
mismo inode). Prueba nueva `tests/qemu_zones_test.sh`. Rebasada sobre `main`
`89efed9` (PIN24, Copihue v0.45.24). `make qemu-test` 285 `ok` (272 de PIN24
+ 13). `kernel.bin` 656800 → 682310 bytes; `.bss` 467540 → 468392; fin de
imagen `0x5127f4` → `0x518eee`; `stage2.bin` 2521 sin cambio. Falla contra
el código de antes en `FAIL: fs append /m/mq name=mq: fs fail 11|`. Detalle
en `docs/zonas.md` y `RESUMEN.md`. No hay IP por zona.

PIN24, wait (syscall 31) devuelve dos valores: el pid en `rax` y el código de
salida en `rdx` (`let (pid, code) = syscall2(31, pid, flags);`). `sys_user` es
`syscall fn ... -> (i64, i64)`; `sys_wait` devuelve `WaitRes { pid, code }`.
En todo error (`WAIT_E_*`, `SYS_E_CTX`, -1 de una zona que niega la 31) `rdx`
es `WAIT_NOCODE` = -1, que nunca es un código (>= 0). Las demás syscalls dan
en `rax` lo mismo y 0 en `rdx` (antes, lo que dejara el kernel). Se quita
`ptr`: la ABI es `wait(pid, flags)`, el kernel no escribe en memoria del
proceso para wait, se van `user_w8_ok` y `WAIT_E_FAULT` (el -64 queda sin
usar). `fork` y `fwait` imprimen `rdx=`; `tests/qemu_fork_test.sh` lo exige en
cada borde y prueba una zona que niega la 31 (`zone exec zf fwait`); falla
contra el pin (`f5bbb97`) con `falta [fork wait=3 rdx=7]`. `make qemu-test`
272 `ok` (271 antes). Tamaños sin cambio (`kernel.bin` 656800, `.bss` 467540,
fin `0x5127f4`, `stage2.bin` 2521). Pedido nuevo a Copihue: `--axe2` sin datos
escribe texto > imagen (`docs/PEDIDOS_COPIHUE.md`).

PIN24, pin de Copihue v0.45.24 (`40b815e`), desde v0.45.19 (salta v0.45.20 a
v0.45.23). El árbol compila sin errores ni cambios: el `-S` de `boot`, `stage2`,
el kernel y los 24 programas de usuario es igual con las dos versiones salvo la
línea de versión del encabezado. Las reglas nuevas de escape de direcciones del
marco (0.45.20–0.45.23) no encuentran nada; ninguna función se llama `syscall2`
ni se llama directo a una `syscall fn`. `kernel.bin` 656800 bytes, `.bss`
467540, fin de imagen `0x5127f4`, `stage2.bin` 2521: iguales. `make qemu-test`
271 `ok`, como antes. v0.45.24 trae el retorno doble de syscall (`syscall2`,
`-> (i64, i64)`), que cierra el pedido de la etapa 4.

WEB, servidor HTTP/1.0 de anillo 3. `src/user/httpd.lap` es un AXE2 del
compilador (`--flat 0x400000 --axe2 --checked`) sobre las syscalls TCP 17, 18,
20, 21 y 22; `tcp plant` lo escribe como `httpd` y `exec httpd` lo corre.
Escucha en el 80, una conexión a la vez, lee hasta la línea en blanco (2048
bytes, 5 s), contesta y cierra: `/` (HTML), `/estado` (texto), 404, 501 con
`Allow`, 400; `HEAD` sin cuerpo. Sale solo tras 60 s sin conexiones (`httpd
fin peticiones=N`), porque `exec` no devuelve el shell mientras corre.
`/estado` muestra `ticks` y `pmm_free` **en vivo**: no se agregan syscalls (la
etapa 4 usa del 29 en adelante); la syscall 7 con el nombre reservado
`@estado` no lee un archivo, el kernel copia los dos u64 en los datos de E/S
(`zone_sys_read`, `zone.lap`). Solo la zona global; en una zona da -1 y cuenta
en `niega`. La 6 con ese nombre da -12 (-1 en una zona). Además
`zona_ticks_cobrados` (syscall 28: ticks cobrados a la zona, que con un
proceso solo incluyen los que espera en `hlt` dentro de `accept`/`recv`; no es
CPU usada) y `peticiones`. Ver `docs/red.md`, «Servidor HTTP». Prueba nueva
`tests/qemu_http_test.sh` (`make qemu-http-test`, y parte de `make
qemu-test`). `kernel.bin` 558118 → 607284 bytes (`httpd_fill`, 1936
escrituras); `.bss` 463156 sin cambios; fin de imagen 0x4f955a → 0x505568
(tope 0x800000); `stage2.bin` 2518 sin cambios. `make qemu-test` da 264 `ok`
(257 antes).
Rebasada sobre `main` `adea930` (etapa 4, Copihue v0.45.19): `kernel.bin` 656800 bytes,
`.bss` 467540, fin de imagen `0x5127f4`, `stage2.bin` 2521; `make qemu-test` 271 `ok`
(264 de la etapa 4 + 7).
`GET /` lleva el lema exacto `LapageriaOS: Seguro por diseño. Observable. Escrito por un copihue.`
(`text/html; charset=utf-8`, `Content-Length` igual al cuerpo). La prueba lo exige
(`FAIL: GET /: cuerpo sin el lema` contra el cuerpo anterior). El CI instala `curl`.

Etapa 4, procesos: fork con copia (syscall 29, sin COW), exec desde anillo 3
(30), wait (31) y exit con código (5 guarda `rdi & 255`; muerto por excepción,
`256 + vector`), con zombis y huérfanos (`fork.lap`, `sched.lap`). Cada
resultado tiene su código con nombre (`FORK_E_*`, `EXEC_E_*`, `WAIT_E_*`,
`docs/exec.md`), distinto de la negación de una zona (-1). `zone fork nombre`
habilita 3, 29, 30 y 31 en una zona. Siguen 2 ranuras de proceso. Prueba nueva
`tests/qemu_fork_test.sh` (en `make qemu-test`; falla contra `2b0d276`):
264 `ok`. `kernel.bin` 607634 bytes, `.bss` 467540, fin de imagen `0x5067e6`.

Etapa 4, pin de Copihue v0.45.19 (`b5b3dcc`), desde v0.45.9 (salta v0.45.10 a
v0.45.18). El árbol compila sin errores nuevos. Cambia el código generado: una
lectura `*p` de un puntero angosto lee al ancho del tipo (`stage2`, `atk2`,
`ataque`, `traza`) y se quitan extensiones redundantes; en `parcpu`, `u8 - 48`
ya no se recorta a 8 bits, y el fuente ensancha el dígito antes de restar.
Ninguno cambia lo que ven las pruebas: `make qemu-test` da las mismas 257
líneas `ok` que la línea base. `kernel.bin` 558118 bytes (igual), `stage2.bin`
2521 (antes 2518), cargador UEFI 7368 (antes 7370).

EX-15, pin de Copihue v0.45.9 (`d934bc4`), desde v0.45.7 (salta v0.45.8).
v0.45.8 vuelve error de compilación un índice constante fuera de rango en la
lectura o en `&a[i]` de un arreglo local y los arreglos `[T; 0]`; v0.45.9 deja
usar una `const` antes de su declaración, rechaza una función, un global, un
`for` o un `match` con el nombre de una `const`, comprueba el índice de un
literal de cadena en todos los modos y hace que el trap de un kernel (y el de
`--checked`) sea `ud2`. El árbol compila sin cambios de código: no hay literales
de cadena indexados ni nombres que choquen con una `const`, y `kernel.bin`
(553951 bytes), `stage2.bin` (2518), `boot.bin`, el cargador UEFI y los 20
programas de usuario salen idénticos byte a byte a los de v0.45.7.
`pmm_test_high` vuelve de `paging.lap` a `pmm.lap`, junto a `pmm_test`: usa
`MAP_OK`, que se declara en `paging.lap` (importado después) y desde v0.45.9 se
ve ahí (con v0.45.7: `use of undeclared variable 'MAP_OK'`). Deshace el rodeo
de VM-01 / EX-14; `pmm`, `pmm high` y `pmm edge` dan lo mismo.
Manejador de #UD (vector 6): el comando `ud2` ya no detiene el kernel. Corre
el `ud2` con una sonda (`ud_run` y `ud_kernel_fault`, `idt.lap`, como la de
`vm null`): el manejador imprime `exception: vector 6 #UD invalid opcode
rip=0x...` (el RIP del `ud2`, 64 bits), vuelve al comando, que imprime `ud2 ok
vec=6 rip=...`, y el shell sigue. Sin la sonda, un #UD de anillo 0 sigue en
`cpu_fault` (imprime y detiene). De anillo 3, `user_kill` imprime antes de
`user killed ... vec=N` la misma línea de `exc_report` (todo vector salvo #PF,
que tiene su propia línea), así que anillo 0 y anillo 3 dan el mismo formato.
Pruebas: `qemu_shell_test.sh` (`ud2` en anillo 0: línea con RIP, `ud2 ok` con
el mismo RIP, `0F 0B` en ese RIP de `kernel.bin` y un `echo` después; antes el
bloque iba al final porque dejaba la CPU en `hlt`) y `qemu_atk1_test.sh` (modo
`u`: la línea de la excepción justo antes de `user killed pid=1 vec=6` con el
mismo RIP, y un `echo` después). Las dos fallan contra `dd54f79`.
`--checked` en un programa de anillo 3: `src/user/chk.lap`, un AXE2 compilado
con `--flat 0x400000 --axe2 --checked`, escribe fuera de un arreglo local con un
índice variable; con v0.45.9 el trap es un `ud2` y `exec chk` muere con #UD en
ese `ud2` (`qemu_axe2_test.sh`, 2c). `exec axe2plant` lo escribe como `chk`.
Cierra el pedido de EX-14 (`docs/PEDIDOS_COPIHUE.md`). El kernel sigue sin
`--checked`. `kernel.bin` 553951 → 558118 bytes: el texto creció 578 bytes y
cruzó una página (`align 4096` antes de los datos, por NX), así que el archivo
suma 4 KiB de relleno; `.bss` 463092 → 463156; fin de imagen 0x4f84d3 →
0x4f955a (tope 0x800000). `stage2.bin` sin cambios (2518 bytes). `make
qemu-test` da 257 `ok` (255 antes).

BOOT-02, kernel grande por BIOS y por UEFI. La imagen (archivo + `.bss`) ya no
es una sola página de 2 MiB: es una región de `KERNEL_IMAGE_MIB` MiB desde
`0x400000` (hoy 4, `0x400000`..`0x7FFFFF`, PD alta [2] y [3]), y de esa
constante del `Makefile` salen el fin de imagen (`0x800000`), el tope del
archivo (8192 sectores, antes 2048), el disco de arranque (9 + 8192 sectores,
antes un disquete de 2880) y los números de `stage2.lap`, `loader.lap` y
`paging.lap`, que `make` comprueba. La etapa 2 valida el marcador antes de leer
(`Kernel empty!` con 0, `Kernel size!` sobre el tope o con el bit 15; antes
arrancaba igual) y mapea una entrada de PD por cada 2 MiB. El cargador UEFI
pide la región entera y rechaza `kernel.bin` vacío o mayor con dos líneas
distintas antes de `uefi: FAIL step=0x00000008`. El kernel deriva la ventana
alta, la reserva del PMM (que ahora informa `pmm fail image` en vez de volver
en silencio), `nx_split` (una tabla por página de 2 MiB), `hh_retire` y `vm map`
de `kimg_end()`; `pmm edge` suma `image-end`. La `.bss` ya no ocupaba sectores
(la pone a cero `_start`). Pruebas: `tests/qemu_bigkernel_test.sh` (kernel con
relleno, 3,6 MB de archivo y `.bss` por encima de 3 MiB, por BIOS y UEFI),
`stage2_big_test.sh` con el tope leído de la etapa 2 y los bordes del marcador,
y bordes de tamaño en `qemu_uefi_test.sh`. `stage2.bin` 1990 → 2518 bytes,
`kernel.bin` 553925 → 553951, `.bss` 463028 → 463092. `make qemu-test` da 255
`ok`.

EX-14, pin de Copihue v0.45.7 (`7c4e5f8`), desde v0.45.6. v0.45.7 comprueba el
índice de `a[i] = v` sobre un arreglo local (trap en hosted o con `--checked`;
con índice constante fuera de rango no compila) y vuelve error indexar un
struct que no es arreglo. Todo el `.lap` compila sin cambios de código. Nada
del árbol usa `--checked` ni hosted, así que ningún binario gana comprobaciones:
`kernel.bin` (553925 bytes), `stage2.bin` (1990), `boot.bin`, el cargador UEFI
y los programas de usuario salen idénticos byte a byte. `make qemu-test` da 243
`ok`. Pedido nuevo en `docs/PEDIDOS_COPIHUE.md`: el trap de `--checked` es una
salida por syscall de Linux y no sirve en el kernel.

VM-01, memoria virtual y paginación (etapa 3). PMM: `free_page` devuelve
`PMM_OK` o un error con nombre (`align`, `range`, `double`, `notowned`) y un
segundo bitmap (`pmm_given`) hace que solo se libere lo que el PMM entregó
(antes liberar la imagen o un hueco del E820 lo metía al pool); `alloc_page`
sigue dando pa o 0 y deja `nomem` o `quota` en `pmm_last_err`. `map_in` ya no
pisa una hoja presente (`exists`) y separa `badva`, `nodir`, `huge`, `nomem`;
`unmap_in` da `notmapped` y devuelve el marco que estaba; `protect_in` cambia
permisos; una tabla nueva de la mitad alta entra sin bit de usuario. El `#PF`
se imprime con el código decodificado y CR2/RIP en 64 bits (antes CR2 salía
truncado). La página 0 ya no está en la identidad baja y `demand_map` solo
cubre `0x200000`..`0x7FFFFFF`: leer NULL en anillo 0 detiene el kernel con
diagnóstico (antes devolvía el IVT). Guardas sin hoja bajo las pilas de
anillo 0 y `#DF` en su propia pila (`TSS.ist1`): un desborde imprime `#DF`
en vez de un triple fault. Comandos `pmm edge`, `vm map`, `vm null`,
`vm kguard`, `vm nullhalt`, `vm kovf`; `tests/qemu_vm_test.sh` nuevo; ataque
`h` (hlt desde anillo 3, `#GP` 0) en `zatk`. `stage2_big_test.sh` compara el
MiB entero con una carga de alto, porque `kernel.bin` + `.bss` ya no dejan un
trozo intacto. `make qemu-test` da 243 `ok` (antes 236); `kernel.bin` pasa
de 535886 a 553925 bytes; `stage2.bin` sigue en 1990.

IDT-01, interrupciones reales. Revisión de lo que ya estaba en la imagen:
IDT de 48 entradas (`limit = 48*16-1`, vectores 0–47), excepciones 0–31 con
vector y código de error (anillo 3 mata solo al proceso, anillo 0 detiene el
kernel), PIC remapeado a 32–47, PIT a 100 Hz con `ticks`, IRQ1 con set 1 a
ASCII, EOI y `sti`. No cambia código del kernel. `qemu_shell_test.sh` ahora
afirma que `sendkey k`, `shift-b` y `shift-1` llegan a COM1 como `kB!` antes de
Enter (antes solo se contaba `kbd_irqs`). `make qemu-test` da 236 `ok`;
`kernel.bin` sigue en 535886 bytes y `stage2.bin` en 1990.

EX-13b, pin de Copihue v0.45.6 (`b3c5d39`), desde v0.45.5. Agrega control de
límites en arreglos globales (lectura, escritura, `&g[i]`, `gs[i].x`) y vuelve
error `let x: i64 = P{...}` y `let q: *P = P{...}`. Todo el `.lap` compila sin
cambios (la IDT es `[IdtEntry; 48]` con `limit = 48*16-1`: no hay escritura fuera
de rango). `kernel.bin` sigue en 535886 bytes. `make qemu-test` pasa completo con
OVMF 2025.11.

UEFI: el cargador tolera páginas bajas que el firmware no suelta. OVMF 2025.11
(Ubuntu 26.04, el nuevo `ubuntu-latest` de GitHub) deja una página de
BootServicesData en 0x87000 y `AllocatePages` de 0x1000..0x9FFFF daba
EFI_NOT_FOUND (`uefi: FAIL step=0x0c`), también con el código de PR 62. Ahora, si la
reserva de golpe falla, reserva página por página y acepta las que no pudo solo
si el mapa final las tiene como LoaderData o BootServices Code/Data (memoria
que tras ExitBootServices es del SO); con cualquier otro tipo falla en el paso 0x0c.
Probado con OVMF 2024.02 / 2025.02 / 2025.11.

EX-13, pin de Copihue v0.45.5 (`41bfa50`), directo desde v0.45.1 (salta
v0.45.2–v0.45.4). v0.45.5 comprueba límites en arreglos locales de structs y en
campos `[T; N]`, copia el struct completo en `let t: P = *pp`, `h.p = e`,
`a[i] = e`, revisa al compilar el tipo de un argumento o valor struct, exige
`let u: P = ...` cuando el valor es un struct sin tipo (`*pp`, `s`, `a[i]`, `h.p`)
y vuelve error devolver una dirección del frame. Todo el `.lap` compila sin
errores. Lo que cambió es el tamaño: `idt[n].campo = v` y `tr_ring[slot].campo = v`
emiten unos 4 bytes más por escritura (+56) y el texto del kernel pasaba de
`0x80000` (`0x80031`; +4 KiB de relleno, `kernel.bin` de 539982 bytes, y
`stage2_big_test` sin trozo que comparar). `set_gate` y `trace_hit_z` toman
`&idt[n]` / `&tr_ring[slot]` una vez y escriben con `->`: el texto termina en
`0x7FF42` (190 bytes de margen, antes 7), `kernel.bin` 535886 bytes (1047
sectores) y `stage2.bin` 1990 bytes.
`make qemu-test` da 235 `ok` (incluido `stage2_big_test`); `make qemu-uefi-test`,
`make qemu-uefi-blk-test` y `make copihue-gaps-test` pasan.

EX-12, pin de Copihue v0.45.1 (`d1a5fc3`), saltando v0.45.0. v0.45.1 trae structs
por valor como retorno, `-> str`/`-> []T` y `str`/`[]T` como campo de struct, y
arregla corrupción de memoria con structs por valor (literal como argumento; copia
desde un campo, un global o `*q`). Vuelve error de compilación `P{...}.x`,
`let p: P = Q{...}`, un literal de struct como argumento en `naked fn` o
`bits 16`/`32`, `gb->ptr[i]` con puntero global, `&x[i]` sobre algo que no es
arreglo ni puntero y un literal de arreglo con más valores o fuera de `let`. Se
revisó todo el `.lap`: ninguno aparece y no hay arreglos locales de structs (los
tres del kernel son globales). Sin cambios de código: `kernel.bin` (535886 bytes,
1047 sectores) y `stage2.bin` (1990 bytes) salen idénticos byte a byte.
`make qemu-test` da 235 `ok` (incluido `stage2_big_test`); `make qemu-uefi-test`,
`make qemu-uefi-blk-test` y `make copihue-gaps-test` pasan.

HR-04, el cargador UEFI usa `ms64 fn` y `--pic` (Copihue v0.44.7). El `naked fn
efi_call` (puente SysV a Microsoft x64 en asm) se reemplaza por una variable
`let f: ms64 fn = tabla[i]; f(...)`; no hay `efi_call2` ni `efi_call4` en el árbol.
`src/uefi/loader.lap` se compila con `--flat 0x1000 --pic` y se quitan los cinco
`naked fn` que solo hacían `lea` por símbolo (`&bloque` los reemplaza). Quedan
`_start`, el trampolín y `efi_enter`. `_start` como `ms64 fn` con el búfer local se
probó y cuelga en QEMU UEFI: ver RESUMEN.md. Kernel sin cambio (535886 bytes);
`loader.bin` pasa de 5858 a 6227 bytes.

EX-11, pin de Copihue v0.44.7 (`53dfca7`). v0.44.7 trae `--flat ADDR --pic` (código
RIP-relative); no se usa todavía y `efi_call*` y los `naked fn` con `lea` no se tocan.
Sin cambios de código: el kernel mide lo mismo (535886 bytes, 1047 sectores). `make
qemu-test` da 235 `ok`.

EX-10, pin de Copihue v0.44.6 (`509746b`), saltando v0.44.5. v0.44.6 trae `ms64 fn`
(ABI Microsoft x64) para UEFI; `efi_call*` no se reescribe todavía. Sin cambios de
código: el kernel mide lo mismo (535886 bytes, 1047 sectores). `make qemu-test` da
235 `ok`; `make copihue-gaps-test` sigue pasando.

HR-03, AHCI detrás de `blk.lap`. Pin de Copihue sin cambios (v0.44.4). (1) `blk`
tiene un backend (`blk_dev`: ATA o AHCI): `blk_rd`/`blk_wr` reemplazan a
`ata_read`/`ata_write` en `blk_read`/`blk_write`, `disk` y `fs`; `blk_open` elige
ATA primero y AHCI si no hay ATA (q35 no tiene IDE), `blk_set_dev` fuerza uno.
Comando `blk [ata|ahci]`; `disk` imprime `ahci ok` en lugar de `ata ok` con el
backend AHCI. El layout de bloques (datos+meta, CRC) no cambió. (2) Pruebas:
`make qemu-ahci-fs-test` (`disk` y `fs` sobre un SATA de datos, con el anfitrión
leyendo `AFS1`/`ABLK` del archivo) y `make qemu-uefi-blk-test` (lo mismo bajo
q35 + OVMF sin IDE, y fallo limpio sin disco; SKIP en `qemu-test` si no hay
OVMF). (3) `docs/hr03-ahci-blk.md`. Falta: elegir puerto/controlador AHCI,
multi-sector, interrupciones, NVMe, GOP, hardware real. Kernel: 535691 bytes,
1047 sectores (antes 535528 y 1046).

HR-03d, CI de `qemu-uefi-blk-test`. (1) `ahci_init` prueba cada controlador
AHCI del bus 0 hasta dar con un disco, y `ahci_find_port` reinicia con COMRESET
y espera el enlace (≤ 200 ms) en un puerto sin DET 3. (2) La prueba UEFI cuelga
el SATA de un `-device ahci` explícito, como `qemu-ahci-fs-test`. No se pudo
reproducir el fallo de Ubuntu aquí (ver RESUMEN).

HR-03e, diagnóstico del CI rojo de `qemu-uefi-blk-test`. (1) Si `ahci_init`
falla dentro de `blk_set_dev(2)`, `ahci_dbg` imprime líneas `ahci dbg ...`: el
código real de AHCI (`blk_open` devuelve el del ATA, 3, y lo ocultaba), la
etapa de `ahci_init`, la página de DMA, y por cada controlador dispositivo,
función, ID, ABAR, CAP, GHC, PI, BOHC y por puerto SSTS, SIG, CMD, TFD, SERR.
Solo sale en fallo. (2) `ahci_handoff`: traspaso BIOS/SO (BOHC) si CAP2.BOH.
(3) CI instala `ovmf` explícito, lista `/usr/share/OVMF` y falla si el Makefile
no halla firmware (`make ovmf-info`). Causa del `dev=none` en Ubuntu: sin
confirmar (ver RESUMEN).

HR-03f, `qemu-uefi-blk-test` en el CI (Ubuntu, QEMU 8.2.2, OVMF 2024.02).
Diagnóstico de HR-03e: puerto con enlace (`ssts=0x113`) pero `sig=0xffffffff`,
`tfd=0x7f`, `cmd=0x6`. `r=3 stage=3` era "ningún puerto con disco SATA" en
`ahci_find_port`. Causa probable (no reproducida aquí): el sondeo leía PxSIG
con PxCMD.FRE=0, y sin FRE el HBA no recibe el FIS D2H que fija la firma; el
firmware dejó el puerto así. (1) `ahci_probe`: parar, CLB/FB, `FRE|SUD|POD`, esperar FR,
COMRESET con FRE si no hay enlace, esperar TFD sin BSY/DRQ (tras un reset vale
0x7F hasta el D2H; 2 s, y otro COMRESET + 4 s), y recién entonces exigir firma 0x101. La página
de DMA se pide antes de sondear (etapas de `ahci_dbg` renumeradas: 3 página,
4 puerto, 6 TFD/ST). (2) Tiempos con el PIT (`ahci_spinoff`): COMRESET de 2 ms
en vez de un lazo de lecturas, handoff BOHC de 2 s. (3) `ahci_map_bar` rechaza
un HBA cuyo CAP lee todo unos. (4) El kernel debe quedar con el texto bajo
0x80000 (4 KiB de relleno más y `stage2_big_test` no tiene dónde comparar):
quedan 7 bytes de margen. Los dos controladores con el mismo ABAR
del diagnóstico no eran un eco PCI: `ahci_map_bar` asigna `AHCI_ABAR` a cada
uno y apaga el anterior antes de pasar al siguiente.

EX-09, pin de Copihue v0.44.4 (`dd708bc`). (1) `f(x)[0] = v` y `*f(x) = v` con
`-> *volatile u32` emiten el store volatile al ancho del pointee; asignar a un
no-lvalue (`f(1) = 5`) es error de compilación con archivo y línea. Cierra el
pedido de prioridad alta de EX-08 / HR-01 punto 1. (2) `make copihue-gaps-test`
pasa de informar un pedido abierto a ser una prueba de regresión
(`tests/copihue/storevol.lap`, `nolvalue.lap`; se va `storecall.lap`).
(3) `ahci.lap`: el rodeo `ahci_mw(off, v)` se reemplaza por `ahci_m(off)[0] = v`
(con `as u32` en los valores anchos, que v0.44.4 exige). Lectura y escritura AHCI
siguen verdes. El cargador UEFI conserva sus punteros locales. `make qemu-test`
completo en verde (218 líneas `ok`). Kernel: 535528 bytes, 1046 sectores (antes
531432 y 1038).

HR-02, UEFI que carga el kernel y AHCI con escritura. El camino BIOS + ATA no
cambia. (1) AHCI: `WRITE DMA EXT` (LBA48, un sector) y `FLUSH CACHE EXT`; comando
`ahci w <lba> [patrón]`; `qemu_ahci_test.sh` escribe el LBA 2000 del disco SATA,
lo relee por AHCI y, con QEMU parado, compara el archivo del disco con el
patrón y el resto con la imagen. (2) UEFI: `src/uefi/stub.lap` pasa a `loader.lap`
y ahora lee `kernel.bin` de la ESP, lo deja en `0x400000`, llama a
`ExitBootServices`, convierte el mapa a E820 en `0x8000` (16 entradas), arma las
tablas y la GDT de stage2 y salta al kernel. `make qemu-uefi-test` ve el banner,
`e820`/`pmm`, el PIT y un `echo` por PS/2 bajo OVMF, y una ESP sin `kernel.bin`
falla en el paso 4 y apaga. Solo QEMU + OVMF: sin pantalla (VGA texto), sin disco
bajo q35, sin hardware real. Kernel: 531432 bytes, 1038 sectores. Documentado en
`docs/hr02-uefi-ahci.md`; `docs/PEDIDOS_COPIHUE.md` suma cinco notas (HR-02) y
`f(x)[0] = v` sigue abierto.

EX-08, pin de Copihue v0.44.3 (`ad9fd12`). (1) `zatk` se arma con
`copihue --flat 0x400000 --axe1 --sizes`; el AXE1 es idéntico byte por byte al
de `mkaxe.sh` y los ataques de AXE1, incluido el marco de 8 KiB, siguen en
verde. `mkaxe.sh -a` acepta ahora AXE1 y AXE2 (`tests/mkaxe_test.sh` con casos
nuevos). (2) `src/user/cal.lap`: `const N` en `[T; N]` y dos `align(4096) let`
(datos en `0x401000`, bss en `0x402000`, comprobado con `--sizes` y corriendo
en `exec cal`). (3) `make copihue-gaps-test` confirma que `f(x)[0] = v` se
descarta sin aviso (pedido de prioridad alta). Kernel: 531240 bytes, 1038
sectores (antes 523044 y 1022). Los otros AXE1 siguen armados a mano.

HR-01, primera tajada de hardware moderno (UEFI, AHCI, NVMe). El camino BIOS +
ATA no cambia. (1) UEFI: `src/uefi/stub.lap` es una aplicación EFI en Copihue,
independiente de la posición, que escribe por COM1 y por `ConOut` y apaga con
`ResetSystem`; `src/uefi/pe.asm` la envuelve en PE32+ (`BOOTX64.EFI`). Nuevos
targets `uefi-image`, `uefi-pe-test`, `qemu-uefi` y `qemu-uefi-test` (los dos
últimos fallan con un mensaje claro si no hay OVMF). `qemu-test` corre la
comprobación estática siempre y el arranque solo si hay firmware. **No carga el
kernel.** (2) AHCI: `ahci.lap` y el comando `ahci [lba]` leen un sector SATA por
DMA (IDENTIFY y READ DMA EXT); `make qemu-ahci-test` compara el CRC-32 de los
sectores 0 y 9 con el del anfitrión y comprueba que ATA sigue igual. Sin
escritura. (3) NVMe: `nvme.lap` y el comando `nvme` solo detectan el controlador.
Kernel: 523044 bytes. Documentado en `docs/hr01-uefi-ahci.md`.
`docs/PEDIDOS_COPIHUE.md` suma cinco pedidos abiertos (el store a `f(x)[0]` que se
descarta sin aviso, el inicializador de global no literal, salida PE/EFI, ABI
MS x64 y datos relativos a RIP en `--flat`); no cierra ninguno.

EX-07, marco local de 8 KiB en un AXE1. `src/user/ataque.lap` (`zatk`) suma el
modo `y`: llama a una función con `let b: [u8; 8192]`. Con el sondeo de pila de
Copihue v0.44.2 (el pin no cambia, `eaadb447`) el prólogo toca la guarda de la
pila AXE1 y el proceso muere con `vec=14 err=0x4 addr=0x40Exxx` antes de que
corra el cuerpo; el kernel y los demás procesos siguen. No hizo falta tocar el
kernel ni el compilador. `tests/qemu_atk1_test.sh` lo exige (`atk_run y`; ahora
4 ataques a la guarda en vez de 3) y `make qemu-stab-test` lo repite con la
batería `atk1`. Documentado en `docs/exec.md` y `docs/zonas.md`.
`docs/PEDIDOS_COPIHUE.md` deja el sondeo en AXE1 como cerrado y repite los
pedidos que siguen abiertos (`--axe1`, `align` de un `let`, `const`, costo de
embeber). Corridas reales y conteos en `patches/RESUMEN.md`.

EX-06, Copihue v0.44.2 y marco local de más de 4 KiB. (1) El pin sube de
v0.44.1 a v0.44.2 (commit `eaadb4472935a542979ebfbd2f7d3c7ebf719212`). El
compilador sondea la pila en los prólogos con marco N ≥ 4096: tras `push rbp` /
`mov rbp, rsp` hace `mov r11, N` y en bucle `sub rsp, 4096` + `or qword [rsp], 0`
+ `sub r11, 4096` + `cmp` / `ja`, y al final `sub rsp, r11` + `or qword [rsp],
0`; los marcos de menos de 4096 quedan igual y la ABI no cambia. Kernel y
programas de usuario se recompilaron sin cambios de código: `kernel.bin` sigue en
514363 bytes (1005 sectores). (2) `atk2 y` (`let b: [u8; 8192]`), que hasta
v0.44.1 saltaba la guarda y caía en la E/S, ahora muere en `0x411xxx` (`vec=14
err=0x4`) con el prólogo, antes de que corra el cuerpo, y solo muere el proceso.
`tests/qemu_axe2_test.sh` ya no lo informa: lo exige (`atk_run y`). (3)
`docs/PEDIDOS_COPIHUE.md` marca como cerrado el pedido de sondeo de pila (EX-03).
Corridas reales y conteos en `patches/RESUMEN.md`.

EX-05, Copihue v0.44.1, AXE2 desde el compilador, pérdida de varios segmentos
en una ráfaga de TCP y guarda en las demos. (1) El pin sube de v0.42.5 a
v0.44.1 (commit `20c46c72ecec4d3190cf5c7ad8a534a259c92b7f`). `pag2` y `atk2` ya
no llevan páginas de datos armadas con `printf` y `dd` en el Makefile: se
compilan con `copihue --flat 0x400000 --axe2 --sizes`, los `let` con valor son
los datos y los `let` sin valor la bss. `scripts/chksizes.sh` compara `--sizes`
(`pag2`: `data=12 bss=4084 text_bytes=8192 image=8204 memsize=12288
entry=0x400000`; `atk2`: `data=20 bss=8172 text_bytes=4096 image=4116
memsize=12288`) y `mkaxe.sh -a` valida la cabecera del compilador (la entrada es
la VA absoluta de `_start`) y deja el `.lap` sin tocar el AXE2; el camino viejo
de `mkaxe.sh` sigue para AXE1. `pag2` pasa a texto de 2 páginas: `where`, con
`align(4096)`, corre en `0x401000` (`lea rax, [rel $]`) y `exec pag2` lo exige;
sigue en 3 páginas y devuelve 9. `atk2w` se arma en el kernel estirando la
imagen a 8192 bytes. `exec hdrcheck` pasa a 29 casos (`entpage2`, válido).
`kernel.bin` creció 16384 bytes por el costo de embeber. (2) `tests/qemu_burst_test.sh`
(`make qemu-burst-test`, también en `qemu-test` y `qemu-stab-test`): cinco
corridas de `tcpsnd` en un QEMU (sin pérdida, dos seguidos, el 20 y el 24, cuatro
seguidos, el 20 y otro a más de un MSS, y los dos últimos). Exige los 32768
bytes íntegros, `fast`, `rtos`, `retx` y `fdrop` por caso y que los `tcp-retx`
de las trazas coincidan con `retx` y tengan `b 0`; la cola perdida se recupera
por timer (no hay ACK repetidos detrás). Nuevo en el kernel: `tcp fault txdrop K
C G` (además pierde el G-ésimo segmento tras la tanda) y `tcp fault left`. No hizo falta cambiar la
lógica de recuperación: en ráfaga la retransmisión rápida se dispara. Un reenvío
manda hasta un MSS de datos contiguos, así que huecos a menos de 1460 bytes se
cubren con uno solo (`retx +1`). Los ecos de RD-03 siguen con `fast 0`: con
respuestas de 1024 bytes caben a lo más 4 segmentos en vuelo y no llegan a 3
ACK repetidos; no hay Early Retransmit. (3) Las demos `user`, `hh`, `nx` y
`sched` ya tienen página de guarda: E/S en `0x401000`, `0x40E000` sin mapa y
pila en `0x40F000` (`build_proc_g`; `user` a mano). Las pruebas miran las hojas
de las tablas del proceso y leen `0x40E000` de verdad desde el kernel
(`guard_probe`: #PF no presente), y `hh` desborda la pila en anillo 3 y exige
`err 6` con cr2 en la guarda y sin fugas. Líneas nuevas: `nx ok guard`, `hh ok
guard`, `user ok guard`, `sched ok guard`. Kernel: 1005 sectores (antes 965).
Corridas reales y conteos en `patches/RESUMEN.md`.

EX-04, página de guarda de la pila de un AXE1 y retransmisión rápida de TCP
probada en QEMU. (1) La pila de un AXE1 compartía la página `0x401000` con la
E/S. La E/S sigue sola en `0x401000` y las páginas de la syscall 8 siguen desde
`0x402000` (llegan hasta `0x40D000`), de modo que los programas existentes y los
16 ataques no cambian; la pila pasa a `0x40F000` (tope `0x410000`) y `0x40E000`
queda sin mapa. Solo lo arma `exec_build` (`build_guard`, `proc_stk`); las demos
`hh`, `nx` y `sched` conservan su distribución. `uptr_range_ok` trata la pila
como región propia (la autoprueba de UDP suma 13 casos). Cuesta una página: un
AXE1 devuelve 7 al salir (antes 6), así que `qemu_big_test.sh` espera `freed=7`
y los cupos de zona de `qemu_zswitch_test.sh` y `qemu_iso_test.sh`, que corren
dos AXE1 en la misma zona, pasan de 12 a 14. `zatk` suma los modos `s`
(recursión sin fin), `t` y `v`; `qemu_atk1_test.sh` exige los 16 ataques de
siempre (negados, mismas direcciones), los 3 nuevos (`#PF` en `0x40Exxx`,
`0x40E000`, `0x40E7F8`) y que con `exec2 zatk hola` y `exec2 hola zatk` muera
solo `zatk` mientras `hola` dice `desde disco`, devuelve 7 páginas y el shell
responde. (2) La retransmisión rápida ya existía, pero en QEMU siempre se
recuperaba por timeout (`fast 0`). Un segmento de 1460 perdido deja a lo más 2
ACK repetidos, porque el búfer de envío (4096) solo da para 3 en vuelo. El
emisor nuevo `tcpsnd` manda 32 KiB en trozos de 256; `tests/qemu_fast_test.sh`
pierde el segmento 20 (`tcp fault txdrop 20 1`) y exige los datos íntegros en
el host, `fast +1`, `rtos +0`, `retx +1`, `fdrop +1`, un solo `tcp-retx` con
`b 0` y, con `tcpdump`, 3 ACK repetidos en la captura antes del reenvío. Con
la condición cambiada a `tc_dupn[t] == 99` la prueba falla (`rtos +1`). No
hizo falta tocar la lógica de TCP (solo `tcp plant` escribe `tcpsnd`): la retransmisión rápida estaba bien. `make
qemu-stab-test` repite ahora también esta prueba. Corridas reales y conteos en
`patches/RESUMEN.md`. Kernel: 965 sectores (antes 941).

EX-03, página de guarda de la pila y estabilidad de los ataques.
(1) La pila de un AXE2 iba pegada a la página de E/S (`0x410000`): un desborde
pisaba el nombre y los datos de las syscalls 6, 7 y 27 y moría recién bajo la E/S,
en `0x40fxxx`. Ahora `0x411000` queda sin mapa, la pila pasa a `0x412000` (tope
`0x413000`) y las páginas de la syscall 8 empiezan en `0x413000`; `uptr_range_ok`
trata la E/S y la pila como regiones separadas (un rango que cruza la guarda da
`-14`). `atk2` suma los modos `t`, `u`, `r` (leer, escribir y ejecutar la
guarda), `v` y `x` (`rsp` dentro de la guarda y bajo la E/S, en el hueco, y un
`push`) e `y` (marco local de 8 KiB). `tests/qemu_axe2_test.sh` pasa de 18 a 23
ataques, exige que el desborde por recursión caiga en `0x411xxx` y que con
`exec2 atk2 pag2` (en los dos órdenes) muera solo `atk2` mientras `pag2` dice
`pag2 ok`, devuelve 9 páginas y el shell responde. Límite conocido: un marco
local de más de 4096 bytes salta la guarda (`atk2 y` sobrevive; la prueba lo
informa y no lo exige) porque el compilador no sondea la pila; pedido en
`docs/PEDIDOS_COPIHUE.md`. (2) Baterías de ataques repetidas: los 16 ataques de
AXE1 salen de `qemu_shell_test.sh` (que mezcla comprobaciones del PIT y no
admite icount) a `tests/qemu_atk1_test.sh`, con `QEMU_EXTRA`. `make
qemu-stab-test` corre 6 veces cada batería, 3 a la vez, con `-icount shift=7` y
sin icount: AXE2 6/6 y 6/6, AXE1 6/6 y 6/6, ninguna falla. Lo único que falló
fue la batería AXE1 sola, en su primera corrida: `zone leak` en el primer
ataque. No era una fuga: `shared_init` toma 2 páginas bajas la primera vez que
se arma un proceso y `zone_run` medía `before` antes, así que el primer `zone
exec` tras el arranque dijo `zone leak` siempre (la prueba grande lo escondía con
un `exec` previo). `zone_run` llama ahora a `shared_init` antes de medir.
`tests/repeat.sh` sale con error si alguna corrida falla y ya no lleva una ruta
absoluta. Kernel: 941 sectores (antes 933).

EX-02, `mkaxe.sh` empaca AXE2 y ataques de anillo 3 contra un AXE2.
(1) `scripts/mkaxe.sh [-d datos.bin] [-b bss] payload.bin salida.axe salida.lap
[funcion]`: sin opciones y con un payload de hasta 4080 bytes sale el mismo AXE1
de siempre (los `.lap` de `hola`, `ataque`, `grande` y `traza` se regeneraron y
son idénticos byte a byte); con `-d`, `-b` o un payload mayor sale un AXE2 de 1 a
16 páginas: texto relleno con ceros hasta la página, datos desde la página
siguiente, bss detrás de los datos (o en la página siguiente al texto si no hay
datos) sin ocupar archivo. El `.lap` de un AXE2 limpia el buffer y solo escribe
las palabras no nulas, y `mkaxe.sh` vuelve a armar el archivo desde el `.lap` y lo
compara con el `.axe`. `tests/mkaxe_test.sh` (`make mkaxe-test`, sin QEMU) revisa
las cabeceras byte por byte, el relleno, la bss y los rechazos. `src/user/pag2.lap`
es el primer AXE2 de verdad (1 página de texto, 1 de datos con marcadores armada
en el Makefile con `printf` y `dd`, 1 de bss): `exec pag2` imprime `pag2 ok` tras
leer los marcadores del archivo y escribir su segunda página. (2) `src/user/atk2.lap`
hace 18 ataques de anillo 3 contra un AXE2, uno por corrida, y los 18 matan solo
al proceso sin fugas: escribir el texto (primer y último byte), ejecutar datos,
bss, página de E/S, pila y página de la syscall 8 (con un `ret` de destino, para
que sobrevivir se note), leer y escribir fuera de sus páginas, desbordar la pila,
kernel, tablas, no canónica, y escribir la segunda página de `atk2w` (texto de 2
páginas). Control: la misma escritura en `atk2` (datos) no mata a nadie. Trece
punteros malos contra la syscall 23 op 5 dan `-14` y el texto queda igual; cinco
rangos válidos que cruzan de página funcionan. (3) La validación de cabecera salió
de `exec_prepare` a `exec_hdr` (mismos mensajes) y ahora exige los 8 bytes
reservados de un AXE2 en cero. `exec hdrcheck` estropea la cabecera de `pag2` en 28
casos y los pasa por `exec_hdr`. `tests/qemu_axe2_test.sh` (`make
qemu-axe2-test`, también en `make qemu-test`). Los 16 ataques de AXE1 de
`tests/qemu_shell_test.sh` no se tocaron. Sigue pedido a Copihue: datos y bss en
`--flat`, y alinear una función a una página (`docs/PEDIDOS_COPIHUE.md`, EX-02).

EX-01, programas de modo usuario de varias páginas y `qemu_udp_test` estable.
(1) `exec2: udpdos no abrió sus sockets` (PR 45, primera corrida) era una
carrera: la syscall 1 escribe un carácter y el PIT puede cortar a un proceso a
mitad de línea, así que con `exec2` salía `udp dos listenudp ptr denied` y la
marca de la prueba dejaba de ser una línea. Se reprodujo en `main` con
`-icount shift=7`, 6 a la vez: en 12 corridas, una dio la misma línea y otra
`woke 0 -> 0` (la prueba suponía que el despertar por llegada ocurría siempre);
en otras 6, una dio `no line 'udp listen'`. Ahora la salida de los programas del disco va
por líneas enteras (`usermode.lap`: búfer por proceso, vaciado en el `\n` con
interrupciones apagadas y antes de cualquier mensaje del kernel sobre el
proceso; las demos de `sched` siguen carácter a carácter porque su prueba usa
la mezcla de letras). `udp_recv` imprime `udp block <puerto>` al dormir y la
prueba manda cada datagrama al ver esa línea (sin interrupciones entre la
marca y el sueño, así que `blk` y `woke` ya no dependen de quién llegó
primero); el único que cuenta `woke` es el que durmió primero y se le manda
primero. `tests/qemu_udp_test.sh` copia la imagen (corridas en paralelo) y
acepta `QEMU_EXTRA`. Con shift=7 aparecía además `exec fail 1` / `exec fail 8`
en `udp plant` (timeout ATA: 5 s virtuales son 39 millones de instrucciones);
el tope pasa a 60 s del contador del PIT. (2) AXE2: `exec` carga programas de 1
a 16 páginas (cabecera de 32 bytes con bytes de texto y tamaño en memoria; texto
de solo lectura y ejecutable, datos y bss de lectura y escritura sin ejecución).
La página de E/S pasa a `0x410000`, sola; la pila a `0x411000` y las páginas de
la syscall 8 a `0x412000`. Los AXE1 siguen como estaban (`0x401000`, `0x402000`).
Los búferes de las syscalls 6, 7 y 27 se buscan con `uio_base()` y los rangos
de UDP, TCP y trazas se validan por regiones (`uptr_range_ok`). Un proceso
puede tomar hasta 32 páginas (eran 16). Programa de prueba `src/user/grande.lap`
y `tests/qemu_big_test.sh` (`make qemu-big-test`, también en `make qemu-test`).
Pedidos nuevos al lenguaje en `docs/PEDIDOS_COPIHUE.md` (EX-01). Detalle en
`docs/exec.md`.

OB-03, espacio en `par`, `zone ls` con CPU y cierre de la etapa 7.
`par.bin` estaba en 4078 de los 4080 bytes que admite `mkaxe.sh`. El modo de
CPU por zona (`k<d>`) pasa a un programa propio, `src/user/parcpu.lap`
(`zone parcpu` lo escribe como `parcpu`; Makefile, `kernel.lap` y `.gitignore`
lo registran), y `par.bin` baja a 3919 bytes (`parcpu.bin`: 665). No se subió el
tope: el código de usuario es una página de 4 KiB y sus búferes están en
direcciones fijas (`docs/PEDIDOS_COPIHUE.md`). `parcpu` ya no depende solo del
plazo de 60 s: lee el contador a lo sumo 2000000 veces y, si no llega, sale
solo y deja `0` en `r<pid>`; el modo `n9` (1000 lecturas) ejerce esa salida y
`tests/qemu_cpu_test.sh` la comprueba y exige que ningún `parcpu` haya salido
por tope. `zone ls` agrega `cpu=<cuota>/20 tot=<ticks>` al final de cada línea
(las pruebas que anclaban `max=N$` ahora buscan `max=N cpu=`). `docs/zonas.md`
gana «Administración de zonas» (todos los comandos `zone` y una receta) y el
README anota lo que falta de la etapa 7.

FS-05b, prueba de CPU independiente de la velocidad (PR 44). La prueba pedía
67 millones de vueltas fijas y esperaba de ahí ticks disputados; en el runner
de CI una zona tuvo 30 y falló. Ahora el programa gasta CPU hasta que el kernel
le ha cobrado N ticks a su zona (modo `k<d>`, syscall 28 `cpu_ticks`, en la
máscara de `zone sched`). Las cotas no cambian; `tests/repeat.sh` acepta
`sin-icount`.

FS-05, límite de CPU estricto por zona, `fs rm` protegido y disco por tiempo
real (PR 44). (1) Una zona con la cuota agotada y sin otro proceso listo ya no
sigue corriendo: pasa a una tarea ociosa (`idle_loop`, `hlt` sobre pila propia)
hasta que la ventana de 20 ticks se renueva; `zone cpu` muestra `idle=` y
`solo=`. (2) `fs rm` sin `-r` también pasa por la guarda: `/`, `/zonas` y
`/zonas/<nombre>` se rechazan sin tocar el disco. (3) El ATA espera por tiempo
real, leyendo el contador del canal 0 del PIT (cada 16 sondeos, rendición a los
5 s), sin ticks, `hlt` ni interrupciones; `tests/qemu_ata_test.sh` con
`-icount shift=4`.

FS-04. (1) El `exec fail 1` con `-icount shift=4` era un timeout ATA: las
esperas del estado (BSY, DRQ, fin de escritura) acababan a las 200000
lecturas de `inb`, que miden instrucciones, mientras QEMU completa la E/S en
tiempo del anfitrión; con varias QEMU a la vez el tope se agotaba antes que
el disco. Ahora se espera por ticks del PIT con `hlt` (5 s). Prueba
`tests/qemu_ata_test.sh`. (2) `fs rm -r` rechaza `/`, `/zonas`,
`/zonas/<nombre>` y rutas con `.`, `..` o componentes vacíos; nuevo
`zone rm <nombre> <ruta>` (borrado dentro de la raíz de la zona). (3) Cuota
de CPU por zona: `zone cpu <nombre> <n>` (n ticks por ventana de 20), con
contadores y `tests/qemu_cpu_test.sh`.

FS-03, estabilidad de pruebas, migración y borrado (`docs/fs.md`).
`tests/qemu_iso_test.sh` ya no es una carrera: el modo `s` de `par` mataba al
pid 2 tras una sola cesión dando por hecho que ya había escrito `r2`; si el PIT
lo cortaba antes, salía `misma zona, pid 2: [], esperaba [11]` (reproducido
con `-icount shift=1`). Ahora el pid 1 espera la marca `r2` por polling con
cesión. `fs migrate` pasa un disco versión 1 a versión 2 en el sitio, sin
perder archivos ni snapshots (reusa los bloques de datos y publica al final;
hasta ahí el disco sigue siendo v1). `fs snap rm <nombre>` borra un snapshot
y libera lo que solo él usaba (`rm` queda reservado como nombre). `fs rm -r
<ruta>` borra una carpeta con todo lo de abajo. Prueba
`tests/qemu_fs3_test.sh` (`make qemu-fs3-test`, también en `make qemu-test`),
con discos v1 de `scripts/mkv1.c` (C) y, opcional, un kernel v1 real.

FS-02, sistema de archivos con directorios, archivos grandes, scrub y raíz
propia por zona (`docs/fs.md`, `docs/zonas.md`, `docs/disco.md`).
Superbloque versión 2: árbol de directorios (rutas con `/`, `fs mkdir`,
`fs ls ruta`, `fs rm` de archivo y de directorio vacío), inodos con 16
bloques directos y uno indirecto (archivos de hasta 72 KiB) y directorios de
varios bloques (hasta 64 entradas). Un disco versión 1 se rechaza con
`fs old version` y no se migra. Lo que queda sin dueño lo libera un barrido
de alcanzabilidad desde la raíz y desde cada snapshot; `fs scrub` verifica el
CRC de todo lo alcanzable y cruza con el bitmap (`fs scrub ok bloques=N`,
`bad bloque=N`, `leak N`). Cada zona ve `/zonas/<nombre>` como `/`: `zone
create nombre paginas` lo crea, el mecanismo de prefijo se eliminó y `..` o una
ruta absoluta se niegan con -1 y suben `niega`. `zone destroy nombre` y la
syscall 27 (solo zona 0): `zone busy` con procesos vivos, `zone destroyed N`
si no; los archivos quedan. Prueba `tests/qemu_fs2_test.sh` (`make
qemu-fs2-test`, también en `make qemu-test`). Cambian dos formatos de salida
que las pruebas viejas ya siguen: `zone ls` muestra `root=` en vez de `pre=` y
`niega` de la zona de prueba pasa de 64 a 91.

Copihue sube de v0.42.4 a v0.42.5 (commit
`ea898c6c2be6f1a1686cf06c5050c31e726ef177`). Se usa lo nuevo donde había
contorno: `irq_save()` / `irq_restore(f)` en las secciones críticas con
`cli()` / `sti()` (`ata`, `net`, `tcp`, `nx`, `hh`, `usermode`, `sched`,
`exec`, `zone`) y en `trace_save_if` / `trace_restore_if`;
`cx = n * 256;` en `stage2.lap`; `0 - *(… as *u8)` directo en `ataque.lap`;
`div_raw` / `rem_raw` en dos ataques nuevos, `r` y `m` (#DE por divisor cero;
`z` sigue con `INT64_MIN / -1`). Detalle en `docs/PEDIDOS_COPIHUE.md`.

El ISN de TCP (y el puerto efímero) se mezcla con `rdtsc()` en lugar del
contador del PIT y el segundero del CMOS; la MAC y los ticks siguen. No es
criptográfico.

OB-02, etapa 7, aislamiento entre zonas: un proceso de una zona no ve, no
señala ni traza a los de otra. Syscalls nuevas 25 `proc_stat` y 26
`proc_kill` (`zone sched` las da junto con `yield`); `trace_read` (24) fuera de
la zona global filtra siempre por la propia zona y niega pedir otra (`-1`);
`trace_ctl` (23) solo contesta las operaciones 4 y 5 (`zone trace` da 23 y
24). Un pid de otra zona da `-3`, igual que uno que no existe, y deja
`zone-deny` con `b` = 4. Prueba `tests/qemu_iso_test.sh` (`make
qemu-iso-test`, en `make qemu-test`): 14 intentos negados, los permitidos,
la misma zona y la global. `par` crece (3265 bytes): el kernel pasa de 722 a
770 sectores y `tests/stage2_big_test.sh` compara desde `0x4A0000` (antes
`0x490000`; la `.bss` llega a `0x487745`).

OB-02, cambio de zona en `switch_to`: `zone sched` (da `yield` a una zona),
`zone par` y `zone pair za zb programa` (dos copias del programa `par` a la
vez, una por zona), con los contadores `zsw_n` / `zsw_chg` y
`zone_note_switch`, que también registra la salida de un proceso con el otro
vivo. Prueba determinista `tests/qemu_zswitch_test.sh` (`make
qemu-zswitch-test`, en `make qemu-test`): 12 cesiones, 13 cambios de
contexto, todos cambian la zona y cada uno deja su `zone-switch`; misma zona
no deja ninguno; global contra zona sí.

Trazas con `rdtsc()`: cada registro del anillo guarda además la marca de
ciclos (`TrEv` pasa de 48 a 56 bytes). `trace dump` y `traza dump` agregan
` c <tsc>` al final de cada línea y la syscall 24 devuelve 7 `i64` por
registro (hasta 32, 1792 bytes). `traza.lap` compacta `do_ptr` con dos
ayudas (`c23`, `c24`) para caber en 4080 bytes (3926). Prueba en
`tests/qemu_trace_test.sh`: la marca es positiva y crece en 32 `pit` seguidos.

Copihue sube de v0.34.1 a v0.42.4 (commit
`795252ce322f12d1b14274f5b9bec7cb3a6ac2c9`). Sin cambios de código salvo
`src/user/ataque.lap`: los ataques 3 y 4 ya no necesitan la dirección en un
`*u8` local, porque v0.42.4 emite bien la dirección absoluta de 64 bits.
Los errores nuevos del compilador no se dispararon en ningún archivo.

OB-01: observabilidad (`trace.lap`, `docs/trace.md`). **Sondas:** de 11 a 20
(se suman `irq-kbd`, `irq-net`, `udp-rx`, `udp-tx`, `tcp-state`, `tcp-retx`,
`tcp-rst`, `zone-switch`, `zone-deny`), cada una prendida o apagada por
separado. **Anillo:** 64 registros (eran 32) de 48 bytes, con zona;
`trace dump` agrega ` z <zona>` al final de cada línea. **Syscalls:** 23
`trace_ctl` (prender, apagar, leer contador, vaciar, nombre) y 24
`trace_read` (hasta 32 registros con filtro de sonda, zona y pid), con los
punteros validados como UDP y TCP; las zonas las niegan. **Programa:**
`traza` (`trace plant`, luego `traza ls|count|on|off|dump|clear|ptr|zone`).
**Prueba:** `tests/qemu_trace_test.sh`, también en `make qemu-test` y como
`make qemu-trace-test`. El kernel pasa de 649 a 714 sectores; la prueba de la
etapa 2 grande compara desde `0x490000` (la `.bss` llega a `0x480283`).

RD-03: TCP endurecido (`tcp.lap`). **Bloques:** 8 TCB (eran 6, 64 KiB de
`.bss`); sin bloque libre se recicla el TIME_WAIT más viejo y, si no hay, el
SYN recibe RST\|ACK sin reservar nada (`full`); `listen`/`connect` dan `-24`
limpio; cola de 3 hijos llena descarta el SYN (`bklog`). **Cola fuera de
orden:** 4 bloques por conexión, los bytes van al anillo de recepción en su
posición final y se funden al llegar el hueco; ACK repetido por cada segmento
adelantado. **RTT/RTO (RFC 6298):** SRTT/RTTVAR por conexión, Karn, RTO de 3 s
tras retransmitir el SYN; RTO inicial 50, mínimo 20 y máximo 400 ticks (tres
desviaciones documentadas). **Congestión (RFC 5681/6582):** ventana inicial de
2 segmentos, arranque lento, evitación, timeout (`ssthresh`, `cwnd = 1`),
retransmisión rápida con 3 ACK repetidos, recuperación con ACK parciales;
`tc_max` separa lo más alto enviado de `tc_nxt`, que retrocede en un timeout.
**`tcp fault`:** `rxdrop`, `txdrop`, `swap` y `off` pierden o reordenan
segmentos con datos dentro del TCP del invitado (no en la red). **Programas:**
`tcpmulti` (eco de 2 conexiones a la vez por proceso, `exec2 tcpmulti
tcpmulti`) y `tcphog` (llena los bloques con hijos pendientes). **`tcp stat`**
suma `ooo oodrop fast rtos full bklog recyc rtts rtt rto cwmax fdrop peak
fswap`. **Pruebas** (`make qemu-test`): `tcp test` agrega cola fuera de orden,
RTT con valores exactos, congestión, agotamiento y fallas inyectadas; en QEMU,
4 ecos simultáneos de 64 KiB idénticos (2 servidores con `exec2`), eco íntegro
con pérdida (2 recibidos, 1 enviado) y con un segmento reordenado, y 8 de 8
bloques ocupados con RST\|ACK al siguiente SYN y `used 0` después. **No
probado:** la retransmisión rápida con tráfico real (en QEMU el invitado se
recuperó por timeout), pérdida de un solo segmento en la red (la inyecta el
TCP del invitado), `exec2` dentro de una zona. Kernel: 331 992 bytes, 649
sectores (544 antes; unos 29 KB son las dos imágenes de usuario nuevas, el resto TCP y sus pruebas), `.bss`
termina en `0x47726C` (tope de `stage2_big_test`: `0x480000`).

RD-02: TCP mínimo (`tcp.lap`). **Protocolo:** handshake de 3 vías activo y
pasivo, ISN aleatorio (xorshift mezclado con el PIT, el CMOS y la MAC; no
criptográfico), ventana de recepción de 4096 anunciada en cada segmento,
ACK por segmento, solo en orden (lo demás se descarta con ACK), retransmisión
con timer desde el PIT (RTO 50 ticks duplicado hasta 400, go-back-N, 8
intentos), cierre FIN en ambos sentidos con TIME_WAIT de 200 ticks, y RST
para puertos sin socket y al cerrar con datos sin leer. Seis TCB con 4 KiB
de envío y 4 KiB de recepción. Sin congestión, RTT, SACK ni cola fuera de
orden. **Syscalls 17..22** `listen/accept/connect/send/recv/close` con plazo
en ticks (duermen como el `recv` de UDP), la misma validación de punteros
(`uptr_range_ok`, ahora compartida con UDP) y la misma negación por zona;
`zone net` agrega 12..22. **Programas:** `tcpeco` (eco en el 7001) y
`tcpcli` (conecta al host), sin globales (la página de código es de solo
lectura). **Pruebas** (`tests/qemu_tcp_test.sh`, dentro de `make qemu-test`;
`make qemu-tcp-test` solo ella): `tcp test` sin dispositivo; eco de 64 KiB
aleatorios con socat por `hostfwd` (`cmp` idéntico y suma de bytes igual en
host e invitado); segunda conexión que cierra primero el invitado; ISN
distintos en el pcap; el kernel conecta a un socat del host por `guestfwd`
con el enlace cortado (`set_link`) para forzar retransmisiones; `connect` a
un puerto cerrado da `-111`; RST a puerto cerrado visto en el pcap; zona sin
red negada y con `zone net` el eco; al final 0 TCB ocupados y las mismas
páginas liberadas por proceso. **Tamaño:** `scripts/mkaxe.sh` ahora escribe
las imágenes de usuario de a 4 bytes en vez de un byte por asignación
(el compilador generaba ≈ 20 bytes de kernel por byte de imagen): el kernel baja de
351 250 a 278 189 bytes aun con TCP, y `stage2_big_test` sigue verde. No hizo
falta subir las ranuras de proceso (siguen siendo dos). Detalle y límites
en `docs/red.md`.

RD-01 (parte 2): UDP completo. **recv bloqueante:** `recv(fd, buf, max,
src, plazo)` duerme al proceso (estado 4) hasta que llega un datagrama a
su socket (`udp_rx` lo pasa a listo) o vence el plazo (`udp_tick` en el
PIT, `-110`). Para dormir se reescribe el marco de retorno y la
instrucción `syscall` se ejecuta de nuevo al despertar; si no hay otro
proceso listo se duerme dentro de la syscall con `sti; hlt`. `yield`
conserva `rbp`. **Varios sockets y procesos:** tabla de 8 sockets con cola
de hasta 64 sobre un pool de 96 slots, hasta 4 fd por proceso (`bind` devuelve el fd; las syscalls 13..15
toman el fd primero; `sys_user` pasa a 5 argumentos), y `exec2 a b` corre
dos programas a la vez. **ICMP port-unreachable** para puertos sin socket
(tope de 20 por 100 ticks). **Anillo de recepción** de 8 a 32 descriptores
y drenaje completo por interrupción; contadores `rxo` y `mpc` en `net
stat`, y `net hold N` para llenarlo a propósito. Programas nuevos
`udpdos` y `udpwait`; `udpeco` pasa a la ABI nueva. **Pruebas** (en
`tests/qemu_udp_test.sh`): dos procesos con tres sockets haciendo eco a la
vez, plazo de 50 ticks, despertar por llegada, ráfaga de 64 en orden con
conteo exacto, port-unreachable visto en el pcap, y anillo lleno con
`nosock + mpc == 40`. **Hallazgo:** con el anillo lleno QEMU pierde
tramas (8 de 40 en la corrida de esta parte): se cuentan en `mpc`, no se
evitan; la ráfaga de 64 con interrupciones armadas no perdió ninguna.
Quedan fuera: `select`, espera infinita, más de dos procesos, `exec2` en
una zona.

RD-01 (parte 1): red por interrupciones y UDP. **(1) IRQ.** El e1000 deja
de sondearse: la línea PCI (`0x3C`; fue la IRQ 11 en QEMU 11.1.3) se abre
en el PIC, `IMS = 0xD4`, y `irq_net` (`net.lap`) lee `ICR`, vacía el anillo
y manda EOI; ARP e ICMP siguen igual pero atendidos ahí. `net_tx` gira
sobre DD en vez de `hlt` (dentro de la interrupción IF está en 0).
`net` imprime `net irq ok` solo si el ARP reply y el echo reply los
atendió la interrupción (`isr >= 2`, `poll == 0`). Hallazgo de la prueba:
el BAR (`0x10000000`) no está en el PML4 privado de un proceso, así que
tocar el chip desde la interrupción o una syscall daba `#PF`
(`cr2=0x100000c0`); `net_cr3_in` / `net_cr3_out` usan CR3 `0x1000` mientras
se toca el chip. Comandos nuevos: `net up`, `net down`, `net stat`. **(2)
UDP** (`udp.lap`): tabla de 4 puertos, cola de 4 datagramas de 512 bytes
por puerto, checksum con pseudo-cabecera (0 aceptado como «sin checksum»),
y syscalls 12 `bind`, 13 `send`, 14 `recv`, 15 `close`, 16 `ticks`. Los
punteros de usuario se validan enteros contra las páginas del proceso
antes de tocarlos; kernel, MMIO, código (para escribir) y fuera de rango
dan -14. Las syscalls no están en la máscara de una zona nueva (-1 y
`niega`); `zone net nombre` las agrega. `src/user/udpeco.lap` es el eco de
anillo 3 (`udp plant`). **Pruebas:** `tests/qemu_udp_test.sh` (parte de
`make qemu-test`; `make qemu-udp-test` solo ella): hostfwd UDP y socat
mandan un datagrama y leen el mismo de vuelta; punteros malos reales dan
-14; zona sin red recibe `udp denied`; zona con `zone net` hace el eco;
el puerto se libera al morir el proceso; `udp test` cubre el checksum a
mano (`0x5C2D`), descartes, cola llena y punteros del kernel sin
dispositivo. **Sin probar:** hardware real (solo QEMU, e1000 82540EM),
IRQ por IOAPIC (el kernel usa el PIC), línea compartida, ráfagas que
llenen el anillo de 8, dos procesos con socket a la vez, y MAC de destino
distinta de la puerta.

SG-02: robustez del kernel antes de la red. **(1) Excepciones de anillo 3.**
Todo vector de CPU salvo `#PF` pasa por `user_exc` (`idt.lap`): de anillo 3
(`CS & 3 == 3`) mata solo al proceso por `user_kill`, igual que `#GP` y
`#PF` (`user killed pid= vec= err= addr=`, página y cupo de zona devueltos,
sigue el otro proceso o el shell); sin planificador (`user`, rama no probada) informa y
vuelve al shell; de anillo 0 sigue siendo `cpu_fault` (diagnóstico y
`hlt`). NMI, `#DF` y `#MC` siguen fatales. Antes cualquier `#UD`, `#DE`,
`#SS`... de un programa de usuario detenía toda la máquina (por lectura del código de entonces, no se midió). Pruebas
nuevas en `tests/qemu_shell_test.sh` con `ataque.lap` (modos `u`, `z`,
`i`): `ud2` da `vec=6 err=0`, `INT64_MIN / -1` da `vec=0 err=0` (Copihue
define `x / 0` como 0, así que no hay otro `#DE` posible: anotado en
`docs/PEDIDOS_COPIHUE.md`) e `int 3` da `#GP err=0x1a` (la puerta 3 es
DPL 0, no llega a `#BP`). La prueba exige vector y error exactos y que los
bytes de `build/ataque.bin` en el RIP sean la instrucción esperada; cada
caso termina con `zone exec ok`, sin `zone leak`, la zona con `pag=0`
`proc=0/` y el shell vivo. El `#UD` de anillo 0 (`ud2` del shell) sigue
imprimiendo su línea y deteniendo. **Sin probar:** `#DB`, `#BP` (opcode
CC), `#OF`, `#BR`, `#NM`, `#TS`, `#NP`, `#SS`, `#MF`, `#AC`, `#XM`,
`#VE`, `#CP`, `#HV`, `#VC`, `#SX` y los reservados: usan el mismo
`user_exc`, pero no hay forma probada de provocarlos (QEMU 11.1.3 da `#GP`
en vez de `#SS` con RSP no canónico). Detalle en `docs/zonas.md`.
**(2) Espacio del kernel.** `kernel.bin` ya no se carga bajo 1 MB: la
etapa 2 lee de a 128 sectores a un rebote en `0x10000` y copia cada trozo
con INT 15h AH=87h a `0x400000`; el kernel se enlaza en
`0xFFFFFFFF80400000` (PD alta [2], una página de 2 MiB que el PMM reserva
entera). El tope pasa de 512 a 2048 sectores (1 MiB de archivo, otro MiB
para la `.bss`): `kernel.bin` 239796 bytes = 469 sectores, 1579 libres en
la región LBA 9..2056 y 823 libres después (2057..2879). El disco de
datos y el FS no cambian. `nx_split` arma la tabla de la imagen (`.text`
sin escritura, resto NX), `hh_retire` retira el rebote `0x10000` en vez
de la imagen y `pmm free` baja de 32480 a 31968. Nueva
`tests/stage2_big_test.sh` (la corre `make qemu-test`): imagen con 2048
sectores, el kernel arranca y 512 KiB de la parte alta del archivo,
volcados con `pmemsave`, coinciden byte a byte. Layout en
`docs/higher-half.md`. Probado solo en QEMU 11.1.3 (TCG, macOS); INT 15h
AH=87h en otro BIOS u hardware no. Copihue: `x / 0` = 0, `cx` no asignable
en `bits 16` y recorte a 8 bits de `0 - *u8` anotados en
`docs/PEDIDOS_COPIHUE.md`; no hay `asm()` nuevo ni Python.

SG-01 (parte 2): (d) anillo 3 contra la memoria del kernel y las páginas
NX, y (e) punteros del kernel como argumento de syscalls. **Bug real
encontrado y arreglado:** un proceso de `exec` o de zona que fallaba en
anillo 3 (`#PF`) no tenía punto de recuperación (`proc_rec0/1`, que solo
arma la prueba `sched`), así que `note_user_fault` imprimía
`pf-cross norec` y paraba TODA la máquina con `hlt`: cualquier programa de
una zona podía colgar el kernel leyendo `0xFFFFFFFF80010000`. Un `#GP`
de anillo 3 (dirección no canónica) también era fatal para el kernel
(`cpu_fault` hace `hlt`). Ahora ambos matan solo al proceso: `user_kill`
(`sched.lap`) imprime `user killed pid= vec= err= addr=`, lo da de baja como
`exit` (devuelve páginas y cupo de zona) y vuelve al shell o al otro
proceso. Los `#PF` con registro de recuperación (prueba `sched`) siguen
igual. Prueba nueva: `src/user/ataque.lap` (un ataque por corrida, modo en
el archivo `zkq`; `zone atk` lo planta como `zatk`), 11 ataques en
`tests/qemu_shell_test.sh`. Detalle y resultados en
[docs/zonas.md](docs/zonas.md). No quedan syscalls con punteros de usuario;
lo que sí se probó para (e) está en ese documento. Quedan sin arreglar y
sin probar los demás vectores de excepción de anillo 3 (`#UD`, `#DE`,
…): por lectura del código siguen deteniendo el kernel. Corrido en QEMU
(qemu-system-x86_64 11.1.3, macOS, `socat` de /opt/homebrew/bin): sin el
arreglo, la prueba se cuelga en `pf-cross norec` en el primer ataque; con
el arreglo, `make qemu-test` termina en 0 (también las pruebas de la parte
1, que sí pasaron). La prueba detectó además que Copihue trunca a 32 bits
un operando absoluto de 64 bits (el ataque 3 leía `0x1000`): anotado en
`docs/PEDIDOS_COPIHUE.md`. `kernel.bin` 235686 bytes (461 sectores).

SG-01 (parte 1): pruebas adversarias de zonas, solo (a) archivos fuera
del prefijo, (b) cuota de memoria y (c) syscalls fuera de la máscara.
(d) anillo 3 contra memoria del kernel y NX, y (e) punteros de usuario,
quedan para otra vuelta. `src/user/zona.lap` intenta 14 nombres fuera
del prefijo (lectura y escritura), 4 largos inválidos, 63 números de
syscall fuera de la máscara (58 del 0 al 63, más 64, 1000, 2^32+1, 2^32+2
y -1), 5 escapes de zona y 40 pedidos de página después del tope.
`tests/qemu_shell_test.sh` revisa lo que el programa no puede falsear:
`niega=64`, `fuga=5`, `max=12`, el directorio del disco (solo aparece
`zan`), la zona `b` intacta, siete `zone create` inválidos que fallan
con `zone fail 11` y una zona de 1 página que da `zone fail 6` sin
filtrar memoria. Cambio en el kernel: `zone ls` agrega `max=`, la
marca de agua de páginas por zona (`zone_hi` en `zone.lap`); no cambia
ninguna decisión del kernel. Bugs de aislamiento encontrados: ninguno
por lectura del código; las pruebas de esta parte no se habían corrido
en QEMU al escribir esta entrada (la parte 2 las corrió: pasan).
`make` compila: `kernel.bin` 198741 bytes (389 sectores, `.bss` 22252),
`zona.axe` 3642 bytes (tope 4080 de código). `tests/qemu_shell_test.sh`
suelta también `hola` antes de plantar `ztest`, para dejar un cupo libre
en el directorio y que un archivo filtrado se vea. `src/bootloader/stage2.lap`:
el comentario sobre `ebx` ahora dice que v0.34.1 lo preserva (y `edx`);
se verificó desensamblando `build/stage2.bin` con `ndisasm -b 16`. No se
leyó la salida de `copihue -S`.

CP-01: el compilador fijado sube de v0.31.0 a v0.34.1 (commit
`330ec195b27c8cd66aa1cf5ee5113c767a1ea5ca`). No hubo cambios de código
en `src/`: `make` compila igual. `kernel.bin` mide 157775 bytes (309
sectores, igual que con v0.31.0) y `stage2.bin` pasa de 1789 a 1805
bytes (máximo 4096): v0.34.1 agrega `push`/`pop` de `edx` y `ebx` en
`bits 16`/`bits 32`. El banner del shell dice v0.34.1 (misma
longitud). El `Makefile` mide tamaños con `wc -c < archivo | tr -d ' '`
en vez de `stat -c %s`, para que corra en macOS y en Linux. El arranque
en QEMU no se probó con esta versión; queda para el CI. Lo que sigue
describe la imagen con v0.31.0.

Kernel en Copihue v0.31.0 (commit
`495bb4b54d3fba77ed83aa51c0d2362ea9ebd621`). `git ls-remote` devuelve
ese commit para el tag, para `HEAD` y para `refs/heads/main`. `git -C
build/copihue rev-parse HEAD` después del `make` también, y
`copihue --version` imprime `Copihue 0.31.0`. v0.31.0 rechaza un
entero más ancho en un campo, un elemento, un store, un argumento o
un `return` sin `as`. El lado derecho va entre paréntesis. Este árbol
agrega los 75 que lista el CHANGELOG de Copihue para estos archivos,
y uno más en `nx.lap`: `p[0] = (old) as u8`. `old` es el byte leído
de `.text` (`movzx` a `i64`); el `as` lo devuelve a `u8` y el store
es `mov byte`, sin otra máscara. No es una PTE. El bit 63 vive en
`i64` y en `u64`: `pte_nx_bit` hace `shl` de 63 y la hoja se escribe
con `mov qword`. Un directorio no lleva ese bit, porque `>>` es
aritmético y `(e >> 12) << 12` ensuciaría la dirección. Los 75 son
el store que ya recortaba v0.30.0: la celda VGA, el dígito, la
tecla, los bytes de la GDT y de la MAC, los campos `u32` del disco y
del CRC-32, los bytes del checksum, el `u16` del descriptor de envío
y el límite de la IDT (767, cabe en 16 bits). Un `as` de esos 75 no
agrega una máscara que el store de v0.30.0 no tuviera. `hola.bin` y
`zona.bin` no necesitaron `as` nuevo.

v0.30.0, incluido en este pin, recorta `u8`/`u16`/`u32` después de cada
operador y `volatile` forma parte del tipo del puntero. Un
`(byte & 255) << 8` quedaba en 0: `ata_id_word`, la MAC del e1000, el
ethertype, el largo y el fragmento IP, el id y la secuencia ICMP, el
opcode ARP y el byte impar de `net_csum` ensanchan ese byte con
`as i64` antes del desplazamiento. El CRC-32 y el checksum par siguen
en un acumulador sin tipo (`i64`). `parse_int` resta `'0'` solo en un
dígito; el `movzx` no cambia 0..9. `fs_commit` suma 1 a un campo
`u32`: el valor que vuelve al campo es el del store recortado de
antes. `e_rd` enmascara 32 bits. Las páginas se calculan en `i64`.
No hubo un error de `*volatile` asignado a un puntero sin `volatile`.
El caso mínimo del `<<` y la lista de conversiones implícitas
puntero/entero están en `docs/PEDIDOS_COPIHUE.md`.

Bit NX y W^X, traído de la rama sobre Copihue v0.29.4. Con `-cpu
qemu64`, CPUID `0x80000001` EDX bit 20 está puesto y el kernel prende
EFER.NXE (MSR `0xC0000080`, bit 11) y CR0.WP. La página de 2 MiB de
PD[0] pasa a 512 páginas de 4 KiB: `.text` (`0x10000`..`0x33000`, 35
páginas) queda ejecutable y sin escritura; datos, `.bss`, pilas, heap
y el MMIO llevan el bit 63. `.data` y `.bss` comparten la página
`0x34000`. En esa rama, el comando `nx` en QEMU 8.2.2 imprimió fetch
`err=0x00000011` `cr2=0x00033000`, escritura `err=0x00000003`
`cr2=0x00010000`, usuario `err=0x00000015` en `0x401000` y `0x500000`
con `nx ok sched` en medio, y `nx ok audit wx=0 leaves=513 code=35
nx=478 huge=0`. `make qemu-test` de esa imagen terminó en 0 e
imprimió `ok   nx fetch=0x00000011 write=0x00000003 user=0x00000015
audit wx=0 leaves=513 code=35 nx=478`. El humo de 10 s con `-cpu
qemu64` salió 124 y mostró `nx efer on` y `nx wp on`. No hay `asm()`
nuevo. Copihue ya tenía `wrmsr`, `cpuid` y el desplazamiento de 63
bits. El detalle está en `docs/nx.md`. El planificador pone
`released_ok` en 0 al entrar a `sched`, porque `nx` también libera
sus dos procesos. Esta imagen junta la red e1000, el nombre
LapageriaOS, las trazas y las zonas ligeras sobre el kernel sin
`asm()`. El planificador guarda el marco del shell con `save_context`
y vuelve con `restore_context`. El PIT y el `#PF` leen el marco de la
CPU por un puntero. El directorio, el superbloque, el metadato del
bloque y la cabecera AXE1 son structs; el disco no cambia. `EthHdr`,
`ArpPkt`, `IpPkt`, `IcmpEcho`, `TrEv` y `ZoneStr` también:
`net_layout`, `trace_layout` y `zone_layout` comprueban `sizeof` y
`offsetof`. Los campos de más de un byte de la trama van en dos
`u8`, en orden de red, así que la trama no cambia. `fs_remove` usa
`FsEnt` y `FsSlot`; el slot del directorio sigue midiendo 64. No
queda `asm()` en el kernel ni en el arranque. `clear_df` es `cld()`
antes de `lodsb` y de `rep_stosd`. `pushfd` / `popfd` queda en
`check_long_mode` (bit ID) y en `trace_save_if` (en 64 bits emite
`pushfq`). `get_e820` escribe el token de INT 15h en `ebx`. En
v0.29.2 un `+` fuera de la condición dejaba el sumando ahí (`di = di
+ 24` dejaba 24) y sin la copia QEMU imprimía `e820 n=1`. v0.29.4
hace `push ebx` / `pop ebx` alrededor de ese `+`. Con `ebx` directo,
QEMU 8.2.2 imprimió `e820 n=7` y `pmm free=32480`. Un store de
dirección no simple y `lgdt` / `lidt` / `invlpg` sin etiqueta todavía
dejan `ebx` modificado; `get_e820` no los usa entre el `int 0x15` y
el `if (ebx == 0)`. El caso está en `docs/PEDIDOS_COPIHUE.md`.

El arranque es `src/bootloader/boot.lap` (512 bytes, firma `55 aa`;
el último byte distinto de cero antes de la firma está en el offset
168) y `src/bootloader/stage2.lap` (en `0x8200`, 1789 bytes). La
etapa 2 pide los sectores que ocupa `kernel.bin`, de a 128 por INT
13h. En esta compilación `kernel.bin` mide 157775 bytes: 309
sectores, LBA 9..317, paquete `10 00 35 01 00 00 00 10 09 00 00 00
00 00 00 00`. `make` suma 22188 bytes de `.bss` y escribe fin de
imagen `0x3befb`. `__bss_end` es `0xFFFFFFFF8003BEFC` (físico
`0x3BEFC`). `stage2.bin` mide 1789 bytes. El pin v0.31.0 sin NX
medía 136835 bytes, 268 sectores, LBA 9..276, paquete `10 00 0c 01
00 00 00 10 09 00 00 00 00 00 00 00`, `.bss` 22060 y fin `0x36CAF`,
con la etapa 2 de 1682. La rama NX sobre v0.29.4 medía 149053 bytes,
292 sectores y `__bss_end` `0x39cac`, y `stage2.bin` en 1678. La
imagen NX de v0.31.0 todavía enlazada en `0x10000` medía los mismos
149053 bytes, 292 sectores, paquete `10 00 24 01 …`, `.bss` 22124,
fin `0x39ca9` y `stage2.bin` en 1682. Los 75 `as` no agregan
instrucciones. El `as u8` de `nx.lap` tampoco.

El kernel queda enlazado en `0xFFFFFFFF80010000`
(`copihue --flat` de v0.31.0). NASM `-f bin` no rellena hasta esa
dirección: el archivo empieza en `_start`. La etapa 2 arma la
identidad baja y la ventana `0xFFFFFFFF80000000` (PML4[511] =
`0x4003`, PDPT[510] = `0x5003`, PD en `0x5000`), pone RSP en
`0xFFFFFFFF80090000` y salta con `jmp rax` (`FF E0`). `nx_init`
parte las dos páginas de 2 MiB. `.text` (`0x10000`..`0x35000`, 37
páginas) queda ejecutable y sin escritura en las dos tablas; el
resto lleva el bit 63. `hh_retire` borra de la tabla baja las
páginas `0x10000`..`0x3C000`. VGA, E820, las tablas y las pilas de
`0x60000` para arriba siguen en identidad. GDT, IDT y TSS viven en
la `.bss`, así que después de eso solo se alcanzan por la ventana
alta. El PDPT compartido de cada proceso apunta su slot 510 a la PD
`0x5000`, sin bit de usuario. El comando `hh` comprueba RIP, RSP, el
`#PF` de `0x10000` y el de anillo 3 sobre `0xFFFFFFFF80010000`. La
auditoría sigue en `wx=0`: `leaves=981 code=37 nx=944`. El comando
`user` ve `err=0x4` en `0x10000`, porque esa página ya no está. El
detalle está en `docs/higher-half.md`. No hubo pedido nuevo a
Copihue: `--flat` con esa dirección basta.

El archivo puede pasar de `0x20000`; imagen y `.bss` tienen que
terminar antes de `0x58000` (la pila de `0x60000` crece hacia abajo).
`make` rechaza un kernel de más de 512 sectores. El disquete tiene
2880 sectores y después del LBA 8 quedan 2871, así que el tope que
aprieta es esa pila, no los 1.44 MB. 512 sectores caben: el kernel
máximo terminaría en el LBA 520 y sobrarían 2359. Con esta `.bss`, ese
tope llegaría a `0x5566c`, todavía antes de `0x58000`. Cada proceso tiene
su PML4 y el PIT hace round-robin. La imagen la construyen `make all`
y la comprueba `make qemu-test`. El árbol de trabajo ya no incluye el
lenguaje Tempo ni sus salidas generadas.

En v0.28.1 un `while` y un `if` saltan por los flags, y un store de
constante no pasa por `rax`. `src/user/zona.lap` pide la cuota con
`r = syscall(8)` y `if (r == 0 - 1)`. `r` está en la pila. El
ensamblado está en `docs/PEDIDOS_COPIHUE.md`.

En QEMU 8.2.2, `make qemu-test` del pin v0.31.0 sin NX terminó en 0. El
script imprimió ticks 100 → 200 en 935 ms,
ticks 200 → 417, `keyboard IRQ count=151`, `cr3=0x1000 pml4=0x2023
pdpt=0x3023`, `e820 n=7`, `pmm free=32480 base=0x0000000000100000
end=0x0000000007fe0000`, `gdt ok`, `pmm ok, high page 0x00201000`,
letras `babababababa`, `round-robin timer=29 yield=4`, `exit freed
7+6 pages, pmm back to 32473`, `trace counters ok`, `ata ok, blk ok,
blk corrupt detected`, `trace syscall ok`, `trace off ok`, `exec
desde disco, missing, bad magic, bad size, corrupt`, `zone fs,
denied, syscall, quota mem 32473, escape`, `net arp, ping, drop`,
`trace overflow ok`, `ud2 -> #UD`, y en el segundo arranque `fs
persist v2, snap v1, corrupt detected`. `gdt load` y después `gdt ok`
salen también en el humo de ese pin: `lgdt(&gdtr)` corre en QEMU. El
PIT, la IRQ1, el `#PF` y el `#UD` salen con la IDT cargada por
`lidt`. El round-robin, el retorno de `user` y la zona usan
`save_context` y `restore_context`. Ese humo de 10 s, sin `-cpu
qemu64` y sin disco de datos, salió 124. La serie mostró `e820 n=7`,
las siete entradas, `pmm free=32480`, `gdt load`, `gdt ok`, `timer:
ticks=100`, `timer: ticks=200` y `lapageria>`. No se probó `reboot`,
`clear`, el teclado a mano, TCP, UDP, AHCI, NVMe, el bit NX ni un
kernel en la mitad alta. El borde `gen == 0xFFFFFFFF` de `fs_commit`
no se ejecutó.

En la rama NX sobre Copihue v0.29.4, con `-cpu qemu64`, el script
imprimió ticks 100 → 200 en 1037 ms, ticks 200 → 418, `keyboard IRQ
count=151`, `cr3=0x1000 pml4=0x2023 pdpt=0x3023`, `e820 n=7`, `pmm
free=32480 base=0x0000000000100000 end=0x0000000007fe0000`, `ok   nx
fetch=0x00000011 write=0x00000003 user=0x00000015 audit wx=0
leaves=513 code=35 nx=478`, `pmm ok, high page 0x00201000`, letras
`baabaabababb`, `round-robin timer=28 yield=4`, `exit freed 7+6
pages, pmm back to 32472`, `trace counters ok`, `ata ok, blk ok, blk
corrupt detected`, `trace syscall ok`, `trace off ok`, `exec desde
disco, missing, bad magic, bad size, corrupt`, `zone fs, denied,
syscall, quota mem 32472, escape`, `net arp, ping, drop`, `trace
overflow ok`, `ud2 -> #UD`, y en el segundo arranque `fs persist v2,
snap v1, corrupt detected`. El humo de 10 s con `-cpu qemu64`, sin
disco de datos, salió 124. La serie mostró `e820 n=7`, las siete
entradas, `pmm free=32480`, `nx efer on`, `nx wp on` y `lapageria>`.
No se probó `reboot`, `clear`, el teclado a mano, TCP, UDP, AHCI,
NVMe ni un kernel en la mitad alta.

En la imagen anterior (v0.31.0 y NX, kernel en `0x10000`), tres
`make qemu-test` seguidos en QEMU 8.2.2 con `-cpu qemu64` terminaron
en 0. La línea NX fue la misma las tres veces: `ok   nx
fetch=0x00000011 write=0x00000003 user=0x00000015 audit wx=0
leaves=513 code=35 nx=478`. También coincidieron `keyboard IRQ
count=151`, `cr3=0x1000 pml4=0x2023 pdpt=0x3023`, `e820 n=7`, `pmm
free=32480`, `exit freed 7+6 pages, pmm back to 32472` y `zone quota
mem 32472`. Lo que cambió entre corridas: ticks 100 → 200 en 935 ms,
934 ms y 946 ms; ticks 200 → 416, 418 y 419; letras `abbaababbaab`,
`babababababa` y `abababababba`; `round-robin timer=38`, `27` y
`29`, las tres con `yield=4`. El humo de esa imagen salió 124 y
mostró `nx efer on` y `nx wp on`, sin `hh on`.

En esta imagen, tres `make COPIHUE=/tmp/copihue qemu-test` seguidos
en QEMU 8.2.2 con `-cpu qemu64` terminaron en 0. Las dos líneas
estables fueron `ok   nx fetch=0x00000011 write=0x00000003
user=0x00000015 audit wx=0 leaves=981 code=37 nx=944` y `ok   hh rip
rsp low=#PF user wx=0 leaves=981 code=37 nx=944`. También
coincidieron `keyboard IRQ count=151`, `cr3=0x1000 pml4=0x2023
pdpt=0x3023`, `e820 n=7`, `pmm free=32480 base=0x0000000000100000
end=0x0000000007fe0000`, `gdt ok`, `pmm ok, high page 0x00201000`,
`exit freed 7+6 pages, pmm back to 32471`, `trace counters ok`,
`ata ok, blk ok, blk corrupt detected`, `trace syscall ok`, `trace
off ok`, `exec desde disco, missing, bad magic, bad size, corrupt`,
`zone fs, denied, syscall, quota mem 32471, escape`, `net arp, ping,
drop`, `trace overflow ok`, `ud2 -> #UD` y, en el segundo arranque,
`fs persist v2, snap v1, corrupt detected`. Lo que cambió entre
corridas: ticks 100 → 200 en 935 ms, 938 ms y 1035 ms; ticks 200 →
415, 419 y 418; letras `babababababa`, `abbababababa` y
`babababababa`; `round-robin timer=25`, `33` y `27`, las tres con
`yield=4`. El humo de 10 s (`timeout 10 qemu-system-x86_64 -cpu
qemu64 -drive format=raw,file=build/lapageriaos.img -display none
-no-reboot -serial file:…`, sin disco de datos) salió 124. La serie
mostró `e820 n=7`, las siete entradas (la usable de 1 MB termina en
`0x7fe0000`), `pmm free=32480`, `gdt load`, `gdt ok`, `nx efer on`,
`nx wp on`, `hh on text=0xffffffff80010000`, `timer: ticks=100`,
`timer: ticks=200` y `lapageria>`. Esa corrida no escribe comandos.
No se probó `reboot`, `clear`, el teclado a mano, TCP, UDP, AHCI ni
NVMe. El borde `gen == 0xFFFFFFFF` de `fs_commit` no se ejecutó. El
`make` de esta sesión usó un `copihue` ya compilado de ese commit;
no clonó `build/copihue`.

El esclavo IDE (`build/data.img`, QEMU index=1) tiene driver ATA PIO
LBA28 y bloques de 512 B con CRC-32 en un sector de metadatos. `disk`
escribe un patrón, lo relee y comprueba que un byte pisado con el
driver (sin pasar por `blk`) hace fallar la lectura. El layout está en
`docs/disco.md`.

Encima de esos bloques hay un sistema de archivos copy-on-write, con
directorio plano, snapshots y rollback (`docs/fs.md`). `make qemu-test`
formatea, escribe, saca un snapshot, reabre el mismo `data.img` y
comprueba que un bloque pisado no se entrega como dato.

`exec` carga un ejecutable plano de 16 bytes de cabecera (`AXE1`,
tamaño, entrada) desde ese disco a un PML4 nuevo (`docs/exec.md`).
`scripts/mkaxe.sh` arma la imagen; `exec plant` la escribe con
`fs_write`. Un magic malo, un tamaño de más o un bloque con el CRC
roto no arrancan el proceso.

Hay zonas ligeras (`docs/zonas.md`): la zona 0 es la global y una
zona nueva niega syscalls, nombres fuera de su prefijo y páginas o
procesos sobre su tope. `zone exec` mete un programa del disco en esa
zona. Al salir, los marcos vuelven al asignador.

`net` habla con el e1000 de QEMU (82540EM) por PCI: ARP de `10.0.2.15`
contra la puerta `10.0.2.2`, IPv4 con checksum e ICMP echo. No hay
TCP ni UDP, y el chip no queda prendido en el arranque. El layout y
la prueba están en `docs/red.md`. Una trama cuyo largo IP no cabe en
el buffer se descarta.

`trace` deja once sondas estáticas y un anillo fijo de 32 eventos
(`docs/trace.md`). Apagada, la sonda es un chequeo. `trace dump`
muestra los últimos eventos; si el anillo se llena, pisa lo viejo y
cuenta los perdidos. No se agregó `asm()`.
