# Kernel en la mitad alta

Desde SG-02 el kernel se enlaza en `0xFFFFFFFF80400000` y la etapa 2 lo copia al físico `0x400000`. Antes se enlazaba en `0xFFFFFFFF80010000` y se cargaba en `0x10000`, y ese `0x10000` no dejaba crecer el archivo: las pilas fijas de `0x60000` para arriba y el borde de 1 MiB limitaban imagen + `.bss` a `0x58000` (512 sectores). La base de la ventana sigue siendo `0xFFFFFFFF80000000`: PML4[511], PDPT[510], y la PD de `0x5000`, donde ahora [0] es la RAM baja (0..2 MiB, con la pila del shell) y desde BOOT-02 [2], [3], ... son la región de la imagen (físico `0x400000`..`0x7FFFFF` con `KERNEL_IMAGE_MIB = 4`: dos páginas de 2 MiB; antes era una sola, [2]). Esa dirección cabe en un desplazamiento con signo de 32 bits. Copihue v0.31.0 la acepta con `--flat`; no hay un pedido nuevo en [PEDIDOS_COPIHUE.md](PEDIDOS_COPIHUE.md) por la dirección.

`0xFFFFFFFF80000000` es un `i64` negativo. `(va >> 39) & 511` igual da 511, y el índice de PDPT da 510. `hh_phys(va)` resta la base y recupera el físico. `kimg_phys()` (`0x400000`) y `kimg_va()` (`hh_base() + 0x400000`) están en `paging.lap`.

## Layout del disco y de la carga (SG-02, BOOT-02)

Desde BOOT-02 todo sale de una constante del `Makefile`, `KERNEL_IMAGE_MIB` (hoy 4; par, entre 4 y 14): la región de la imagen es `0x400000`..`0x400000 + KERNEL_IMAGE_MIB MiB` (`KERNEL_IMAGE_END`, hoy `0x800000`), el tope del archivo es la región entera (`KERNEL_SECTOR_CAP = KERNEL_IMAGE_MIB · 2048` = 8192 sectores) y el disco de arranque mide `DISK_SECTORS = 9 + KERNEL_SECTOR_CAP` (antes era un disquete de 2880 sectores, que limitaba el kernel a 2871 sectores aunque el tope dijera otra cosa). `stage2.lap` (`dw 8192; // KERNEL_SECTOR_CAP`), `loader.lap` y `paging.lap` (`const KERNEL_IMAGE_MIB = 4;`) llevan el mismo número; `make` no compila si no coinciden.

Imagen de arranque `build/lapageriaos.img`, 8201 sectores de 512 bytes (4198912 bytes):

| LBA | Sectores | Contenido |
|---|---|---|
| 0 | 1 | etapa 1 (`boot.lap`) |
| 1..8 | 8 | etapa 2 (`stage2.lap`, cargada en `0x8200`) |
| 9..8200 | 8192 | región del kernel: `kernel.bin` ocupa el comienzo (`ceil(bytes / 512)`), el resto queda reservado |

La `.bss` no ocupa sectores: `nasm -f bin` no la escribe en `kernel.bin` (el archivo es `.text` + `.data`) y `_start` (`kernel.lap`) la pone a cero entre `bss_start()` y `bss_end()`. Lo que limita es la memoria: archivo + `.bss` tienen que caber en la región. El fin real de la imagen es `__bss_end`, y no `kernel.bin` + la suma de los `res*`: `nasm -f bin` empieza la `.bss` (`section .bss align=4096`) en el siguiente borde de 4 KiB después de `.text` + `.data`, y el `align 4096, resb 1` de las pilas (`kstk_area`) rellena hasta 4095 bytes más. `scripts/kimage_end.sh kernel.bin kernel.asm` lo calcula igual que nasm (imprime el inicio y el fin de la `.bss` como offsets desde `0x400000`, y falla ante cualquier línea de la `.bss` que no sepa medir). Lo usan `make`, `tests/stage2_big_test.sh` y `tests/qemu_bigkernel_test.sh`, que además lo compara exacto con el `nx map` del kernel en ejecución. SMF-01: con la suma, el fin daba `0x60FE94` y el real es `0x610EE8`. `stage2_big_test.sh` comparaba entonces el trozo de `0x610000`, que el kernel pone a cero, como si estuviera intacto, y fallaba sin que la etapa 2 tuviera nada que ver. `make` rechaza `kernel too large for stage 2` (más sectores que el tope) y `kernel image and bss reach 0x..., past 0x800000`.

Carga (stage2.lap): primero valida el marcador `KERNEL_SECTORS` que escribe `make`: 0 imprime `Kernel empty!`, más que el tope (o con el bit 15 puesto: `>` es `setg`, con signo) imprime `Kernel size!`, y en los dos casos la etapa 2 se queda en `hlt` sin saltar. Después `INT 13h AH=42h` lee hasta 128 sectores (64 KiB) a `0x1000:0` (físico `0x10000`, el rebote) y `INT 15h AH=87h` copia ese trozo a `0x400000 + 64 KiB · k`. El destino es la base de 24 bits de un descriptor de esa llamada (el byte alto, `copy_gdt+28`, sube de `0x40` a `0x7F`): no hace falta modo irreal ni código en `bits 32`. A20 ya está prendido. Después la etapa 2 arma la PD alta con [0] = `0x83` y una entrada de 2 MiB por cada 4096 sectores del tope: [2] = `0x400083`, [3] = `0x600083`; y salta con `jmp rax` a `0xFFFFFFFF80400000`. El cargador UEFI hace lo mismo: rechaza `kernel.bin` vacío (`uefi: kernel.bin empty`) o mayor que la región (`uefi: kernel.bin too large, max=0x00400000`), los dos con `uefi: FAIL step=0x00000008 status=<tamaño>` y apagado; pide `KERNEL_IMAGE_MIB · 256` páginas en `0x400000` y llena las mismas entradas de PD. La región `0x10000`..`0x1FFFF` (el rebote) queda libre; `hh_retire` la saca de la tabla baja, así que leerla desde anillo 3 sigue siendo un `#PF` no presente (error `0x4`), como antes con la imagen.

El kernel deriva todo de `kimg_end()` y `kimg_pages2m()` (`paging.lap`): `hh_window` acepta `hh_base()` .. `hh_base() + kimg_end()`; `pmm_reserve_image` reserva la región entera (1024 páginas; si la `.bss` pasa del fin no reserva nada e imprime `pmm fail image`, ya no vuelve 0 en silencio); `nx_ranges` y `hh_retire` exigen la `.bss` dentro; `nx_split` arma una tabla de 4 KiB por cada página de 2 MiB (`kimg_pt[]`, `.text` sin escritura y el resto NX) y las cuelga en la PD alta [2 + k]; `vm map` prueba `badva` justo en `hh_base() + kimg_end()`; `pmm edge` suma `image-end -> notowned` (la última página de la región).

Por qué 4 MiB y no más: el objetivo de BOOT-02 era al menos 4 MiB de imagen + `.bss`, y OVMF usa memoria fija desde `0x800000` (tablas de páginas y RAM temporal de SEC/PEI en la `.fdf` de OvmfPkgX64), así que `0x400000`..`0x7FFFFF` es lo que se probó por UEFI. Un valor mayor compila (hasta 14) pero no se probó por UEFI.

El disco de datos (`build/data.img`, [disco.md](disco.md)) y el sistema de archivos ([fs.md](fs.md)) no se tocan: son otro archivo, esclavo del IDE, y el layout de arriba es solo el de la imagen de arranque.

Probado (lo corre `make qemu-test`):

- `tests/stage2_big_test.sh` lee el tope de `build/stage2.lap` (no es un número fijo de la prueba). Arma una imagen con `kernel.bin` seguido de bytes aleatorios hasta el tope (8192 sectores) y la etapa 2 pidiendo el tope: el kernel llega al prompt (`hh on text=0xffffffff80400000`) y la memoria física desde el primer múltiplo de 64 KiB después del fin real de la imagen (`__bss_end`, de `scripts/kimage_end.sh`) hasta `0x7FFFFF` (30 trozos con el kernel de SMF-01: desde `0x620000`) es igual al archivo. Después una carga de alto (`cli; hlt; jmp -3` + aleatorio hasta el tope): los 64 trozos de 64 KiB iguales y RIP en la carga. Y los bordes del marcador: 1 se acepta (RIP en la carga); 0 muestra `Kernel empty!` en VGA; tope+1 y `0xFFFF` muestran `Kernel size!`; en los tres EIP queda en la etapa 2 y no hay prompt ni `hh on`.
- `tests/qemu_bigkernel_test.sh` arma aparte (`make BUILD_DIR=build/kbig KERNEL_PAD_KIB=N`) un kernel con N KiB de relleno `0xA5` al final de `.data`, con N calculado para que el fin de imagen quede a 64 KiB del tope (hoy N = 3030: `kernel.bin` 3656671 bytes, 7142 sectores; `.bss` desde `0xFFFFFFFF8077CBE0` hasta `0xFFFFFFFF807EDCD4`). Por BIOS y por UEFI: prompt, `hh on`, `nx` con `wx=0 huge=0` y `leaves == code + nx`, `pmm edge` y `vm map ok`. Por BIOS además compara con `pmemsave` los bytes del archivo por encima de 2 MiB (físico `0x600000`..).
- `tests/qemu_uefi_test.sh`: `kernel.bin` vacío y de tope+1 bytes fallan en el paso 8 con su línea y apagan; uno de exactamente el tope (carga de alto) se lee entero y salta.

Solo se corrió en QEMU 11.1.3 (TCG, SeaBIOS y edk2 de Homebrew); INT 15h AH=87h en hardware real o con otro BIOS no se probó.

## Mapa

| Qué | Virtual | Físico | Después de retirar la identidad |
|---|---|---|---|
| Etapa 2 | `0x8200` | `0x8200` | Sigue. El salto ya ocurrió |
| Tablas del arranque | `0x1000`..`0x5FFF` | igual | Siguen. CR3 es `0x1000` |
| E820 | `0x8000` | `0x8000` | Sigue |
| Imagen (`.text`, `.data`, `.bss`) | `0xFFFFFFFF80400000` + offset | `0x400000` + offset, hasta `KERNEL_IMAGE_END` (`0x800000`) | Solo la ventana alta (nunca tuvo identidad baja) |
| Rebote de la etapa 2 (INT 13h) | `0x10000`..`0x1FFFF` | igual | Retirado de la tabla baja (`hh_retire`) |
| VGA | `0xB8000` | `0xB8000` | Sigue, supervisor |
| Página nula | `0x0`..`0xFFF` | — | Sin hoja desde VM-01 (`nx_split`): leer NULL en anillo 0 es `#PF` no presente |
| Pilas de proceso, syscall y `TSS.rsp0` | `0x60000`, `0x68000`, `0x70000`, `0x78000`, `0x81000`, `0x86000` | igual | Siguen, supervisor, NX. Desde VM-01 la página más baja de cada una es una guarda sin hoja: `0x58000`, `0x60000`, `0x68000`, `0x70000`, `0x78000`, `0x81000` (cada pila pierde 4 KiB) |
| Pila del shell | `0xFFFFFFFF80090000` | `0x90000` | Las dos vistas; RSP usa la alta. Guarda `0x86000` sin hoja en las dos tablas (VM-01) |
| Pila de `#DF` | `kdf_stack` (`.bss`, 8 KiB) | en la imagen | `TSS.ist1`; la puerta 8 tiene `ist=1` (VM-01) |
| Heap de demanda | `0x200000`..`0x7FFFFFF` | el marco que asigne el PMM | NX, anillo 0. Desde VM-01 `demand_map` solo cubre ese tramo (`demand_zone`); fuera de él un `#PF` de anillo 0 imprime el motivo y detiene el kernel |
| MMIO e1000 | `0x10000000` | igual | Fuera de esta ventana |
| Código y pila de usuario | `0x400000`, `0x401000`, `0x402000` | marcos del PMM | Mitad baja, bit de usuario |
| Página privada de `sched` | `0x500000` | un marco | Mitad baja, bit de usuario |

Las cifras de esta sección y de "Qué se midió" son de v0.31.0 con el enlace viejo en `0xFFFFFFFF80010000` (físico `0x10000`); el layout actual es el de arriba. En ese binario (`ndisasm -b 64` de `build/kernel.bin`, org `0xFFFFFFFF80010000`):

| Símbolo | Virtual | Físico |
|---|---|---|
| `__text_start` | `0xFFFFFFFF80010000` | `0x10000` |
| `__text_end` | `0xFFFFFFFF80035000` | `0x35000` |
| `__data_start` | `0xFFFFFFFF80035000` | `0x35000` |
| `__data_end` | `0xFFFFFFFF8003684F` | `0x3684F` |
| `__bss_start` | `0xFFFFFFFF80036850` | `0x36850` |
| `__bss_end` | `0xFFFFFFFF8003BEFC` | `0x3BEFC` |

El archivo mide 157775 bytes (`0x2684F`) y empieza en `_start` (`55 48 89 E5`). `.text` llega alineado a 4096 en el offset `0x25000`. Entre `__data_end` y `__bss_start` hay un byte de alineación. `put_hex` imprime 32 bits, así que el mapa del comando `nx` muestra `0x80010000` para el inicio de `.text`.

GDT, IDT y TSS están en la `.bss`. `lgdt` y `lidt` reciben esa dirección alta. Al retirar la identidad, esas páginas dejan de estar en la tabla baja y el CPU las sigue por la ventana alta.

> **SG-02.** Las secciones de abajo describen la mecánica con la imagen en `0x10000`. Hoy cambia esto: la imagen no tiene identidad baja (solo la PD alta [2] = `0x400083` y, desde BOOT-02, [3] = `0x600083`, que `nx_split` parte en una tabla de 4 KiB por página con `.text` sin escritura y el resto NX; pide un marco bajo más por cada 2 MiB); las dos tablas de la RAM baja (`kern_low_pt` y `kern_hh_pt`) llevan todo NX porque ya no hay código ahí; `nx_split` pide tres marcos bajos en vez de dos; y `hh_retire` retira de la tabla baja el rebote `0x10000`..`0x1FFFF`, no la imagen. La cuenta de hojas de la auditoría cambia (1521 hojas, 57 de código, 1464 NX en la corrida de SG-02); la prueba solo exige `leaves == code + nx`, `wx=0` y `huge=0`.

## Qué queda en identidad, y hasta cuándo

La etapa 2 arma las dos vistas antes de saltar.

- Identidad baja, como antes: PML4[0] = `0x2003`, PDPT[0] = `0x3003`, PD[0] = `0x83` (2 MiB, físico 0).
- Ventana alta, tablas distintas: PML4[511] en `0x1FF8` = `0x4003` (PDPT en `0x4000`), PDPT[510] en `0x4FF0` = `0x5003` (PD en `0x5000`), PD[0] = `0x83`. El `rep_stosd` de arriba limpia hasta `0x4FFF`. `0x5000` se limpia aparte (1024 dwords).

Hace falta otra tabla de 4 KiB. El alias viejo `0xFFFF800000000000` (PML4[256], PDPT[0]) comparte la tabla baja. Borrar ahí la imagen también borraría ese alias.

`long_mode` deja RSP en `0x90000` para el `push`/`pop` del desplazamiento, luego:

```
rax = 0xFFFFFFFF; rax = rax << 32; rax = rax | 0x80090000; rsp = rax;
rax = 0xFFFFFFFF; rax = rax << 32; rax = rax | 0x80010000; jmp rax;
```

En `build/stage2.bin` (1789 bytes) el final es `mov rsp, rax` / `jmp rax` (`FF E0` en el offset `0x6FA`). `mov eax, 0x80010000` extiende con ceros y el `or` lo junta con `0xFFFFFFFF00000000`.

Desde ahí hasta el final de `nx_init` conviven las dos vistas. `_start`, la consola, el PMM, la GDT y la IDT corren ya en la dirección alta. `nx_split` pide dos marcos bajos, llena las dos tablas de 4 KiB con los mismos flags a partir del rango físico, y apunta PD[0] (`0x3000`) y la PD alta (`0x5000`) a cada una. Después de CR0.WP, `hh_retire` pone en cero las entradas de la tabla baja desde el físico `0x10000` hasta `__bss_end` redondeado a página (`0x3C000`), hace `invlpg` y recarga CR3. La tabla alta no se toca. La serie del humo dice `hh on text=0xffffffff80010000` antes del prompt.

VGA (`0xB8000`), E820, las tablas, la etapa 2 y las pilas de `0x60000` para arriba quedan en la identidad: están fuera de ese rango. La pila del shell también se ve en `0xFFFFFFFF80090000`, porque la PD alta cubre los primeros 2 MiB.

## NX, W^X y el anillo 3

Las páginas cuyo físico cae entero en `.text` llevan flags `1`: presentes, sin escritura, sin usuario, sin NX. El resto de esos 2 MiB lleva `3` y el bit 63. La página de 2 MiB existe solo hasta `nx_split`, antes de cualquier auditoría. La auditoría clasifica por la dirección física de la hoja. El `.text` alto cuenta una vez; el bajo ya no está presente. En las tres corridas, `wx=0` y `huge=0`.

La cuenta de esta imagen: la imagen ocupa `0x10000`..`0x3C000`, 44 páginas. Abajo quedan 512 − 44 = 468 hojas presentes. Arriba, 512. `pf` ya mapeó `0x200000`. Total 981. `.text` es `0x10000`..`0x35000`, 37 páginas. 981 − 37 = 944. Las tres corridas imprimieron `leaves=981 code=37 nx=944`.

Un proceso no reutiliza el PML4 del arranque. PML4[256..511] apuntan a un PDPT compartido, sin bit de usuario. Ese PDPT tiene en [510] la PD física `0x5000`, así que un `#PF` o un `syscall` con el CR3 del proceso sigue pudiendo ejecutar el kernel. El bit de usuario no está en ningún nivel de esa caminata: leer o escribir `0xFFFFFFFF80010000` desde anillo 3 es `#PF` presente, con el bit 2. `hh` mide la lectura con bits 0 y 2 (`(err & 5) == 5`, sin escritura ni fetch) y la escritura con bits 0, 1 y 2 (`(err & 7) == 7`). El planificador pasa al otro proceso (`hh ok sched`) y el shell sigue.

La lectura de anillo 3 de `0x10000` (el comando `user`) ahora es no presente: la identidad de esa página ya no está. El error es `0x4` (bit 2, bit 0 en cero). Antes de retirar la imagen era `0x5`.

`demand_map` sigue rechazando una dirección negativa. La ventana del kernel no se pagina por demanda.

PML4[511] del proceso queda con el bit de acceso (bit 5) porque el kernel corre por ahí. PML4[256] no. La prueba de `sched` compara esas entradas con el bit 5 enmascarado.

## Comando `hh`

`hh` pide `nx_on` y la tabla alta. Imprime RIP y RSP con `put_hex64` y exige los dos dentro de la ventana del kernel (`hh_window`: `hh_base()` .. `hh_base() + kimg_end()`). Después comprueba que la hoja de `0x10000` no está presente, lee ese byte y espera `#PF` con error 0 y CR2 `0x10000` (`hh_kernel_fault` vuelve con `restore_context`, sin mapear). Copia a `0x400000` dos programas desnudos: uno lee `0xFFFFFFFF80010000` y otro, después de `syscall(11)`, lo escribe. El acceso es absoluto (`movzx` / `mov byte` con desplazamiento de 32 bits), así que los bytes copiados siguen apuntando al kernel. El segundo proceso imprime `hh ok sched` antes de su falta. Al volver, `nx_audit` tiene que dar `wx=0`, `huge=0` y `leaves == code + nx`. `nx` y `hh` sueltan sus procesos y restauran CR3 `0x1000` antes de auditar.

## Qué se midió

Copihue v0.31.0, commit `495bb4b54d3fba77ed83aa51c0d2362ea9ebd621`. `build/kernel.bin` 157775 bytes, 309 sectores, LBA 9..317. El paquete de la etapa 2 es `10 00 35 01 00 00 00 10 09 00 00 00 00 00 00 00`. `make` suma 22188 bytes de `.bss` y escribe fin `0x3befb`. `__bss_end` físico es `0x3befc`. `stage2.bin` mide 1789 bytes. `src/kernel/copihue/*.lap` sin `exec_img.lap` ni `zone_img.lap` son 6265 líneas; `hh.lap` son 256. No hay `asm()` en `src/`.

Tres `make COPIHUE=/tmp/copihue qemu-test` seguidos, QEMU 8.2.2, `-cpu qemu64`, terminaron en 0. Los tres imprimieron `ok   nx fetch=0x00000011 write=0x00000003 user=0x00000015 audit wx=0 leaves=981 code=37 nx=944` y `ok   hh rip rsp low=#PF user wx=0 leaves=981 code=37 nx=944`. También `keyboard IRQ count=151`, `cr3=0x1000 pml4=0x2023 pdpt=0x3023`, `e820 n=7`, `pmm free=32480`, `pmm back to 32471`, `zone quota mem 32471`. Los ticks 100 → 200 tardaron 935 ms, 938 ms y 1035 ms; la muestra siguiente fue 415, 419 y 418. Las letras fueron `babababababa`, `abbababababa` y `babababababa`. El round-robin fue `timer=25`, `33` y `27`, las tres con `yield=4`.

El humo de 10 s (`timeout 10 qemu-system-x86_64 -cpu qemu64 -drive format=raw,file=build/lapageriaos.img -display none -no-reboot -serial file:…`) salió 124. La serie mostró `e820 n=7`, las siete entradas, `pmm free=32480`, `gdt load`, `gdt ok`, `nx efer on`, `nx wp on`, `hh on text=0xffffffff80010000`, `timer: ticks=100`, `timer: ticks=200` y `lapageria>`. Esa corrida no escribe comandos.
