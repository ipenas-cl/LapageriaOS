# ZONA-PERSIST-01: persistencia de manifiestos de zonas entre reinicios

Rama `zona-persist-01`, desde `41128de` (main, PR 84: DTRACE-01). Sin push ni
PR. Pin de Copihue sin cambios (v0.45.34). Formato del disco de FS v2 sin
cambios. Nada de Python: el kernel y el programa de prueba en Copihue, la
prueba en bash (el CRC del lado del anfitrión sale del trailer de `gzip`).

## Inventario (cómo estaba en `41128de`)

- **zman.lap** (ZONAS-01): `zone create <manifiesto>` lee un archivo de texto
  `clave=valor` (`zm_parse`, hasta 256 bytes) con `name`, `program`, `mem`,
  `cpu`, `cputot`, `syscalls`, `base`, `ip` y `procs`; `zm_value` valida cada
  valor y `zm_sys_allowed` deja fuera 0, 2, 9, 10, 11, 23, 24, 27, 32 y desde
  33. `zm_create` llenaba la ranura directo. Códigos 30..67 (`zm_slug`).
- **zone.lap**: la tabla de zonas (8 ranuras, `zone_live`, `zone_cap`,
  `zone_mask`, `zone_maxproc`, `zone_st`, `zone_prog`, `zone_mcpu`,
  `zone_cputot`, `zone_ip`...) vive en la `.bss`: se perdía al reiniciar. La
  raíz `/zonas/<nombre>` sí quedaba en el disco. `zone_resolve` niega rutas
  absolutas y `..` con -13; `zone destroy` deja la raíz.
- **fs.lap**: FS v2 copy-on-write; nombres de hasta 15 bytes, rutas de 63,
  archivos de hasta 72 KiB; `fs_read`/`fs_write`/`fs_remove`/`fs_ensure_dir`;
  snapshots y rollback cambian la raíz entera. El kernel no montaba nada al
  arrancar: cada comando hace `fs_open`.
- **kernel.lap**: `kmain` → `pmm_init`, `zone_init`, `idt_init`, `nx_init`,
  dos esperas del PIT y `shell_run`. Ningún acceso al disco antes del prompt.
- **shell.lap**: `cmd_locks` (candados por comando) y `bg_cmd_ok` (lo que se
  permite con zonas en segundo plano).
- **Pruebas**: `tests/qemu_zones_test.sh` arma manifiestos con `fs append` y
  mira cada `zone fail <n> <nombre>`; ninguna prueba reiniciaba con zonas.

## Diseño

- **Dónde**: `/etc/zonas/<nombre>`, un archivo normal de FS v2 (como
  `/etc/zones/` de Solaris). No toca el formato del disco y entra solo en
  `fs snap`, `fs rollback` y `fs scrub`. Está fuera de toda raíz de zona, así
  que una zona no lo alcanza con las syscalls 6 y 7 (-13 con ruta absoluta o
  `..`; una ruta relativa cae dentro de su raíz: -7). El hueco que quedaba era
  `base=`: un clon de `/etc` o `/etc/zonas` le daba a la zona una copia de los
  manifiestos; ahora es 77 `base-protegida`. Se descartó `/zonas/.cfg`:
  queda dentro del árbol que `base=/zonas` clonaría.
- **Formato v1**: texto, `lzm=1`, después `name`, `program`, `mem`, `procs`,
  `cpu`, `cputot`, `syscalls`, `ip`, `autoboot`, todos obligatorios y en ese
  orden (`-` para sin límite o sin IP), y `crc=<8 hex>` con el CRC-32 de
  blk.lap de todo lo anterior. No se guarda `base=` (solo sirve al crear la
  raíz). Orden fijo y CRC al final permiten separar truncado (falta la cola),
  corrupto (CRC o estructura) y versión desconocida (se mira antes del CRC).
  Los valores pasan por `zm_value`: un archivo armado a mano con CRC bueno y
  `syscalls=...,23` da 49 igual.
- **Comandos** (solo el shell, la zona global; se permiten con zonas en
  segundo plano, con `LK_FS | LK_ZONE`): `zone save`, `zone unsave`, `zone
  load`, `zone autoboot <n> on|off` (exige el manifiesto guardado y lo
  reescribe), `zone disk` (valida cada archivo sin cargar) y `zone show` (el
  manifiesto en una línea, desde la memoria: sirve para comparar antes y
  después del reinicio, también la máscara, que ningún otro comando muestra).
  `zone save` relee lo que escribió con la lectura estricta.
- **`zone destroy`**: libera la ranura y deja el manifiesto y la raíz; la zona
  vuelve con `zone load` o al arrancar. `zone unsave` borra solo el archivo.
- **Al arrancar** (`zp_autoload`, en `kmain` antes de `shell_run`): elige el
  backend con `blk_quiet` (un AHCI que falta no imprime `ahci dbg`) y, para el
  ATA, primero `ata_present` (una lectura del estado del esclavo: sin esclavo
  el IDENTIFY esperaba 60 s); sin FS v2 o sin `/etc/zonas`, nada, y el backend
  vuelve a quedar sin elegir. Si hay, carga como `zone load` (`zone autoload ...`) y
  arranca en segundo plano (`zm_boot_bg`) las de `autoboot=1`, con los
  candados del shell tomados, como un comando. Un programa que no carga deja
  la zona `defined` con su `zone fail`. En segundo plano el shell queda libre
  y el fin de la zona sale como `zone bg end`.
- **Refactor mínimo**: `zm_fill` sale de `zm_create`; `zm_ip` puede saltarse
  la zona misma (`zm_ipskip`) al releer su manifiesto (si no, su propia IP
  daba 61).

## Códigos nuevos

| n | nombre |
|---|---|
| 68 | `manifiesto-no-guardado` |
| 69 | `manifiesto-error-es` |
| 70 | `manifiesto-sin-cabecera` |
| 71 | `manifiesto-version-desconocida` |
| 72 | `manifiesto-truncado` |
| 73 | `manifiesto-corrupto` |
| 74 | `manifiesto-nombre-distinto` |
| 75 | `manifiesto-no-es-archivo` |
| 76 | `manifiesto-no-escrito` |
| 77 | `base-protegida` |
| 78 | `sin-fs-v2` |
| 79 | `autoboot-invalido` |

Inexistente (68), E/S (69), negación de ruta en una zona (-13), corrupto (73),
truncado (72) y syscall prohibida (49) son valores distintos; la negación de
un comando fuera de la global sigue siendo `zone denied`.

## Archivos

- `src/kernel/copihue/zpersist.lap` (nuevo), `zone.lap` (códigos,
  `zone_auto`, despacho), `zman.lap` (`zm_fill`, `zm_base_cfg`, `zm_ipskip`,
  nombres), `blk.lap` (`blk_quiet`), `ata.lap` (`ata_present`), `kernel.lap` (import y `zp_autoload`),
  `shell.lap` (candados, `bg_cmd_ok`, `help`).
- `src/user/zpget.lap` (nuevo, AXE2): desde la zona pz intenta leer y escribir
  `/etc/zonas/pz` y lee el archivo del arranque anterior.
- `tests/qemu_zpersist_test.sh` (nuevo), `Makefile` (fuente, regla de
  `zpget_img.lap`, `qemu-zpersist-test`, `qemu-test`, `clean`, `help`),
  `.gitignore`.
- `docs/zonas.md` («Persistencia de manifiestos»), `docs/fs.md`, `README.md`,
  `CHANGELOG.md` y este `RESUMEN.md`.

## Prueba

`tests/qemu_zpersist_test.sh`: tres arranques de QEMU sobre el mismo
`data.img` (el disco se crea en cero y no se toca entre arranques).

1. Disco en cero: nada de `zone autoload`. Bordes (30, 50, 68, 40, 63). pz
   con `mem=12 procs=2 cpu=10 cputot=5000 syscalls=1,5,6,7,8 ip=10.0.2.31
   program=zpget`; `/zonas/pz/f`; `zone save` escribe exactamente el archivo
   esperado, con el mismo CRC que calcula `gzip`; `zone autoboot pz on`. zpget
   en pz: -13, -13, -7, -13, -13, lee `f`, escribe `g`. `base=` 77. Un archivo
   malo por código: E/S (`fs corrupt`) 69, 70, 71, 72, 73, 74 con CRC bueno,
   75, 49 con syscall 23 y con 24 (CRC bueno), 79. `fs scrub ok` y apagado.
2. El kernel carga pz y qz, rechaza los 10 malos con su código sin crear zona,
   y arranca pz en segundo plano: zpget lee `f` del arranque 1. `zone show`
   igual al del arranque 1 (cuota, procs, cpu, cputot, máscara, IP, programa,
   autoboot), `zone list`, `zone ls`, la raíz. `zone load` (ya=2), `zone
   destroy qz` + `zone load`, `fs snap` + `zone unsave qz` + `fs rollback`,
   `zone autoboot pz off`, limpieza y `fs scrub ok`.
3. pz y qz cargadas con autoboot=0: ninguna arranca.

## Verificación

`make qemu-test` completo (Copihue v0.45.34, OVMF de Homebrew, UEFI
incluido): **338 `ok`**, 0 FAIL, 0 SKIP, salida 0. Son los 325 de `41128de`
más los 13 de `qemu_zpersist_test.sh`. Las únicas apariciones de «FAIL» están
dentro de líneas `ok` (la de `-icount` «sin FAIL» y las tres `uefi: FAIL
step=...` que la prueba de UEFI espera a propósito).

Dos corridas anteriores fallaron y se corrigió el kernel, no las pruebas:

1. `qemu_ahci_fs_test` esperaba `blk dev=none` tras un `blk ahci` fallido: el
   sondeo del arranque había dejado elegido el ATA. Ahora, sin nada que
   cargar, el backend vuelve a quedar sin elegir.
2. `stage2_big_test` (BIOS sin disco de datos) no llegó al prompt en 20 s: el
   IDENTIFY a un esclavo IDE que no existe espera el tope de 60 s. Ahora el
   sondeo del arranque lee una vez el estado del esclavo (`ata_present`) y,
   sin esclavo, pasa directo a AHCI.

| | `41128de` | ZONA-PERSIST-01 |
|---|---|---|
| `stage2.bin` | 2521 B | 2521 B (tope 4096) |
| `kernel.bin` | 811573 B | 837169 B (+25596), 1636 sectores (tope 8192) |
| `.bss` | 1050673 B | 1052825 B (+2152) |
| fin de imagen | `0x5c6a66` | `0x5cd6ca` (tope `0x800000`) |
| `zpget` (AXE2) | — | nuevo |


## Qué NO se hizo

- No se guarda el estado (`running`, `exited`...), los contadores ni la cuota
  de `zone cpu` de la corrida: una zona cargada empieza `defined`.
- Las zonas sin manifiesto (`zone create <nombre> <páginas>`) no se guardan.
- El CRC no autentica (no hay firma); protege el aislamiento.
- Ninguna syscall nueva: los manifiestos se manejan solo desde el shell.

## Pedidos a Copihue

Ninguno: Copihue v0.45.34 compiló todo sin cambios ni rodeos;
`docs/PEDIDOS_COPIHUE.md` sin cambios.
