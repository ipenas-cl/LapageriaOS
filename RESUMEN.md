# BOOT-02: un kernel grande en BIOS y en UEFI

Rama `boot-02-kernel-grande`, base `main` 2148224 (PR 69, Copihue v0.45.7, sin
cambiar el pin). Sin push ni PR. Meta: al menos 4 MiB de imagen + `.bss`.

## Línea base (2148224, antes de tocar nada)

`make all` y `make qemu-test`: exit 0, **243 `ok`**, ningún `FAIL`.
`kernel.bin` 553925 B, `.bss` 463028 B, fin de imagen `0x4f8479`,
`stage2.bin` 1990 B, `lapageriaos.img` 1474560 B (2880 sectores), cargador UEFI
`loader.bin` 7059 B. La auditoría del pedido se verificó y era correcta.

### El "margen de 31623 B", corregido

Ese número es solo el de `tests/stage2_big_test.sh`: 1 MiB − (kernel.bin +
.bss) = 1048576 − 1016953, porque esa prueba rellenaba el archivo hasta 2048
sectores y medía cuántos trozos de 64 KiB quedaban intactos. No era un límite
del kernel. Los márgenes reales en 2148224 eran:

| Límite | Tope | Usado | Libre |
|---|---|---|---|
| Archivo (`KERNEL_SECTOR_CAP` 2048 sectores) | 1048576 | 553925 | 494651 |
| Imagen + `.bss` (una página de 2 MiB, `0x600000`) | 2097152 | 1016953 | 1080199 |
| Disco (disquete de 2880 sectores) | 2871 sectores | 1082 | 1789 |
| `stage2.bin` (8 sectores) | 4096 | 1990 | 2106 |

## Opción elegida: A (subir los topes y mapear más páginas, con el tamaño validado al arrancar)

Por qué: la `.bss` ya no ocupaba sectores, y la carga por tramos de 64 KiB ya
existía (el marcador es de facto el encabezado de tamaño). Lo que limitaba era
la página única de 2 MiB y los topes repetidos en Makefile, stage2, UEFI y
kernel. A lo resuelve con una sola constante y cabe holgado en stage2 (2518 de
4096 B). B (encabezado + carga por tramos) agregaba código a stage2 sin tocar
la página única; C (solo subir el cap) no alcanza: el PMM y `nx_split` fallan
con la `.bss` fuera de la página. C quedó incluida en A.

Región elegida: `KERNEL_IMAGE_MIB = 4` (`0x400000`..`0x7FFFFF`). Es la meta, y
no más porque OVMF usa memoria fija desde `0x800000` (SEC/PEI); un valor mayor
compila (par, hasta 14) pero no se probó por UEFI.

## Qué se hizo (archivo y función)

- `Makefile`: `KERNEL_IMAGE_MIB = 4` (con `$(error)` si no es par entre 4 y 14)
  y de ahí `KERNEL_IMAGE_BYTES`, `KERNEL_IMAGE_END` (`0x800000`),
  `KERNEL_SECTOR_CAP` (8192) y `DISK_SECTORS` = 9 + 8192 (reemplaza
  `FLOPPY_SECTORS = 2880`). La regla de stage2 exige `dw 8192; //
  KERNEL_SECTOR_CAP` en `stage2.lap`; las de kernel y cargador exigen `const
  KERNEL_IMAGE_MIB = 4;` en `paging.lap` y `loader.lap`. Exporta
  `KERNEL_IMAGE_MIB` y `KERNEL_IMAGE_END` a las pruebas. `KERNEL_PAD_KIB=N`
  (solo para la prueba, siempre con `BUILD_DIR` aparte) compila una copia de
  `kernel.lap` en `$(BUILD_DIR)` que además importa `pad.lap` (`section ".data"
  { data kernel_pad { times N*1024 db 0xA5; } }`); sin la variable el build es
  el de siempre. Targets nuevos `qemu-bigkernel-test` y `stage2-big-test`;
  `qemu-test` corre `qemu_bigkernel_test.sh` al final.
- `src/bootloader/stage2.lap`: `data kern_cap` (el tope); `load_kernel` rechaza
  antes de leer: 0 → `kernel_empty` ("Kernel empty!"), bit 15 puesto o `>` tope
  → `kernel_size` ("Kernel size!"), los dos con `hlt` sin fin. El bit 15 se mira
  aparte porque `>` es `setg` con signo. `setup_page_tables` mapea en un bucle
  una entrada de 2 MiB por cada 4096 sectores del tope (PD alta [2] =
  `0x400083`, [3] = `0x600083`), escribiendo dos palabras de 16 bits.
- `src/uefi/loader.lap`: `const KERNEL_IMAGE_MIB`; `efi_main` dice `uefi:
  kernel.bin empty` o `uefi: kernel.bin too large, max=0x00400000` y sigue con
  `efi_die(..., 8, size)`; `AllocatePages` de `KERNEL_IMAGE_MIB * 256` páginas;
  `efi_tables` llena las mismas entradas de PD.
- Kernel:
  - `paging.lap`: `const KERNEL_IMAGE_MIB`, `kimg_size()`, `kimg_end()`,
    `kimg_pages2m()`; `hh_window` usa `kimg_end()`; `kimg_va()` sin número
    repetido.
  - `pmm.lap`: `pmm_reserve_image` reserva hasta `kimg_end()` y devuelve 1/0;
    `pmm_init` imprime `pmm fail image` si la `.bss` no cabe (antes volvía 0 en
    los dos casos y nadie lo miraba). `pmm_e820_hole` usa `kimg_end()`. `pmm
    edge` suma `image-end -> notowned` (`free_page(kimg_end() - 4096)`).
  - `nx.lap`: `nx_ranges` y `hh_retire` exigen la `.bss` antes de `kimg_end()`;
    `nx_split` arma una tabla por página de 2 MiB (`kimg_pt[8]`) y las cuelga
    en la PD alta [2 + k]. `nx_audit` no cambió.
  - `vm.lap`: `vm map` prueba `badva` en `hh_base() + kimg_end()`.
- `tests/qemu_shell_test.sh`: el tope de la `.bss` es `KERNEL_IMAGE_END`, no
  `0x600000`; exige `pmm edge image-end -> notowned`.
- Docs: `docs/higher-half.md` (layout, carga, por qué 4 MiB, pruebas),
  `docs/nx.md` (nota BOOT-02), `docs/hr02-uefi-ahci.md` (pasos 2, 3 y 7),
  `README.md` (tabla de LBA y topes), `CHANGELOG.md`.

## Qué NO se hizo

- No se subió `STAGE2_SECTORS` (stage2 cabe: 2518 de 4096 B).
- `.bss` fuera del disco: ya estaba hecho (nasm `-f bin` no la escribe y
  `_start` la limpia); solo se documentó y lo prueba la `.bss` del kernel
  grande, que queda por encima del relleno.
- No se probó un `KERNEL_IMAGE_MIB` distinto de 4 por QEMU (sí que `make` rechaza
  uno impar). Por UEFI más de 4 chocaría con `0x800000` de OVMF.
- No hay prueba en QEMU del rechazo de `make` con un kernel grande de más
  (sería otra compilación de ~30 s en cada CI); el guardia del `Makefile` es el
  de antes con el tope nuevo, y lo mostró la corrida contra el árbol viejo.
- Hardware real: no.
- No se tocó `docs/seguridad.md` ni el tag `legacy-tempo`. `patches/` (sin
  versionar, ya estaba) no se tocó.

## Qué prueba cubre cada cosa

| Qué | Prueba | Línea que lo exige |
|---|---|---|
| BIOS, kernel grande: `kernel.bin` > 2 MiB y archivo + `.bss` > 3 MiB | `tests/qemu_bigkernel_test.sh` | `ok   kernel grande armado: relleno 3030 KiB, kernel.bin 3656671 bytes (7142 sectores), .bss 463092, fin de imagen 0x7edcd3 (tope 0x800000)` |
| BIOS: prompt, `hh on`, nx W^X, `.bss` > 3 MiB, PMM, vm | idem | `ok   BIOS: kernel grande en el prompt, hh on, nx audit wx=0 huge=0 leaves=2023, bss 0x8077cbe0..0x807edcd4, pmm edge (image, image-end) y vm map ok` |
| BIOS: copia del archivo por encima de 2 MiB | idem | `ok   BIOS: los 1559519 bytes de kernel.bin por encima de 2 MiB (físico 0x600000..0x77cbdf) están en memoria` |
| UEFI, mismo kernel grande | idem | `ok   UEFI: kernel grande en el prompt, hh on, nx audit wx=0 huge=0 leaves=2023, ...` |
| Tope BIOS: copia íntegra de la región entera | `tests/stage2_big_test.sh` | `ok   stage2 big: 8192 sectores (tope) de una carga de alto copiados a 0x400000, los 64 trozos de 64 KiB coinciden y RIP está en la carga` |
| Tope BIOS con el kernel real | idem | `ok   stage2 big: 8192 sectores (tope) cargados a 0x400000, el kernel real arranca y los últimos 3145728 bytes (48 trozos de 64 KiB) coinciden` |
| Marcador 1 | idem | `ok   stage2 marcador 1: se acepta, copia un sector y salta a la carga` |
| Marcador 0 | idem | `ok   stage2 marcador 0: 'Kernel empty!' en VGA, la etapa 2 se detiene (EIP=00008abd), sin prompt ni hh on` |
| Marcador tope+1 | idem | `ok   stage2 marcador 8193: 'Kernel size!' en VGA, ...` |
| Marcador 0xFFFF (signo) | idem | `ok   stage2 marcador 65535: 'Kernel size!' en VGA, ...` |
| UEFI size 0 | `tests/qemu_uefi_test.sh` | `ok   uefi: kernel.bin empty / uefi: FAIL step=0x00000008 status=0x00000000, apaga, sin salto ni banner` |
| UEFI size tope+1 | idem | `ok   uefi: kernel.bin too large, max=0x00400000 / uefi: FAIL step=0x00000008 status=0x00400001, apaga, sin salto ni banner` |
| UEFI size = tope | idem | `ok   kernel.bin de 4194304 bytes (el tope): se lee entero, salta y RIP está en la carga` |
| Última página de la región reservada | `tests/qemu_shell_test.sh` y bigkernel | `pmm edge image-end -> notowned` |
| Constantes iguales en las 4 unidades | `make` | reglas de `$(KERNEL)`, `$(STAGE2)`, `$(UEFI_STUB)` |

`stage2_big_test.sh` lee el tope de `build/stage2.lap`: si `KERNEL_IMAGE_MIB`
cambia, la prueba sigue el tope nuevo. `qemu_bigkernel_test.sh` calcula el
relleno para dejar el fin de imagen a 64 KiB del tope: si el kernel real crece,
el relleno se achica y la prueba sigue exigiendo > 2 MiB de archivo y > 3 MiB
con la `.bss` (falla con un mensaje claro si el kernel real ya no deja lugar).

## Línea FAIL de cada prueba nueva contra el código viejo

Se corrieron las pruebas nuevas en un worktree de 2148224 al que solo se le
agregó el mecanismo de relleno del `Makefile` (`KERNEL_PAD_KIB`), no los topes
ni el mapeo:

1. `qemu_bigkernel_test.sh`, BIOS: el build no se arma.
   ```
   kernel.bin: 3656645 bytes, bss 463028, image end 0x7edc79 (max 0x600000)
   kernel too large for stage 2
   FAIL (big kernel): make KERNEL_PAD_KIB=3030 no armó el kernel grande
   ```
   Segunda parte, a mano: stage2 viejo con el marcador puesto a mano (7142) e
   imagen de 9 + 7142 sectores con el kernel grande: **no arranca en falso**.
   QEMU terminó solo (triple falta con `-no-reboot`; la `.bss` cae fuera de la
   única página mapeada), 0 prompts por COM1.
2. UEFI, cargador viejo + kernel grande en la ESP:
   ```
   uefi: esp kernel.bin size=0x0037cbdf
   uefi: FAIL step=0x00000008 status=0x0037cbdf
   ```
3. `stage2_big_test.sh` contra el stage2 viejo (con `dw 2048; //
   KERNEL_SECTOR_CAP` agregado solo en `build/stage2.lap` para que la prueba
   encuentre el tope): pasan las cargas de 2048 y el marcador 1, y
   ```
   FAIL (stage2 big): marcador 0: qemu terminó (se esperaba 'Kernel empty!' y alto)
   ```
   (el stage2 viejo salta a la imagen vacía y hay triple falta).
4. `qemu_uefi_test.sh` contra el cargador viejo:
   ```
   FAIL: falta 'uefi: kernel.bin empty'
   ```
   (el viejo daba `FAIL step=0x08` con size 0 y con size grande, sin decir cuál).

## Resultado

`make all`, `make qemu-test` (incluye `uefi-pe-test`, `qemu-uefi-test`,
`qemu-uefi-blk-test`, `stage2_big_test.sh` y `qemu_bigkernel_test.sh`): exit 0,
**255 `ok`** (243 + 4 de stage2 big + 3 de UEFI + 5 del kernel grande), ningún
`FAIL` ni `SKIP`. `scripts/chksizes.sh` corre dentro de `make all` y pasa.
QEMU 11.1.3, macOS, edk2 de Homebrew.

Tiempo agregado al CI: `qemu_bigkernel_test.sh` compila un kernel más (~30 s)
y arranca una vez por BIOS y una por UEFI; `stage2_big_test.sh` suma tres
arranques cortos que se detienen en la etapa 2; `qemu_uefi_test.sh` tres
arranques de OVMF que apagan en segundos. La imagen de disco pasa de 1,4 MB a
4,2 MB (las pruebas la copian; es despreciable).

## Tamaños y márgenes

| | Antes (2148224) | Después |
|---|---|---|
| `kernel.bin` | 553925 B, 1082 sectores | 553951 B, 1082 sectores |
| `.bss` | 463028 B | 463092 B (`kimg_pt[8]`) |
| Fin de imagen | `0x4f8479` (tope `0x600000`) | `0x4f84d3` (tope `0x800000`) |
| Libre imagen + `.bss` | 1080199 B | 3177261 B |
| Tope del archivo | 2048 sectores (1 MiB), libre 494651 B | 8192 sectores (4 MiB), libre 3640353 B |
| `stage2.bin` | 1990 B (libre 2106) | 2518 B (libre 1578) |
| `lapageriaos.img` | 1474560 B (2880 sectores) | 4198912 B (8201 sectores) |
| `loader.bin` (UEFI) | 7059 B | 7370 B |
| Kernel grande de prueba | — | 3656671 B de archivo, fin `0x7edcd3` |

stage2 creció 528 B: cuatro comparaciones, dos mensajes, dos `naked fn` y el
bucle de PD, cada uno con los push/pop que Copihue emite en 16 bits.

## Pedidos a Copihue · Lenguaje

Ninguno nuevo. Todo se hizo con lo que hay (`times N db` en un `data` dentro de
`section ".data"`, `const`, u16 en 16 bits). Nota: `>` sobre u16 en 16 bits
sigue siendo `setg` con signo (ya documentado), por eso el bit 15 se rechaza
aparte; una comparación sin signo (`setb`/`seta`) para enteros sin signo
evitaría ese paso.
