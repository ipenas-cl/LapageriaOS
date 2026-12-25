# LapageriaOS

<p align="center"><img src="docs/branding/lapageriaos-banner.jpg" alt="LapageriaOS: seguro por diseño, observable, escrito por un copihue" width="720"></p>

Sistema operativo x86-64 seguro por diseño: privilegios mínimos, memoria protegida (NX y W^X, kernel en la mitad alta), aislamiento por zonas, trazas integradas y sistema de archivos con checksums y snapshots. El kernel y el arranque están escritos en [Copihue](https://github.com/ipenas-cl/copihue), un lenguaje propio, sin ensamblador en línea. Lapageria rosea es el nombre científico del copihue, la flor nacional de Chile. Antes se llamó AtomicOS.

[![License: MIT](https://img.shields.io/badge/License-MIT-blue.svg)](LICENSE)
[![Version](https://img.shields.io/badge/version-0.8-green)](VERSION)
[![CI](https://github.com/ipenas-cl/LapageriaOS/actions/workflows/ci.yml/badge.svg)](https://github.com/ipenas-cl/LapageriaOS/actions/workflows/ci.yml)

Versión de kernel **0.8**, en desarrollo activo. Cada cambio arranca en QEMU y pasa `make qemu-test` en CI. Lo que ya está y lo que falta de cada etapa está en la [hoja de ruta](#hoja-de-ruta).

## Qué arranca hoy

`make all` escribe `build/lapageriaos.img`, una imagen cruda de 2880 sectores de 512 bytes (1474560 bytes). No queda ningún `.asm` en esa imagen.

| LBA | Qué es | Dónde queda en memoria |
|---|---|---|
| 0 | `boot.lap`, `copihue --boot`, 512 bytes, firma `55 aa` | `0x7C00` |
| 1..8 | `stage2.lap`, `copihue --flat 0x8200` | `0x8200` |
| 9..8200 | kernel (hasta 8192 sectores = `KERNEL_IMAGE_MIB` · 2048), `copihue --flat 0xFFFFFFFF80400000` | físico `0x400000`; VA `0xFFFFFFFF80400000` |

La etapa 1 solo carga los 8 sectores de la etapa 2. La etapa 2 habilita A20, lee el kernel con INT 13h (a un rebote en `0x10000`) y lo copia a `0x400000` con INT 15h AH=87h, guarda el mapa E820 en `0x8000` y entra en modo largo. CR3 queda en `0x1000`, con PML4[0] `0x2003`, PDPT[0] `0x3003` y PD[0] `0x83` (identidad de los primeros 2 MiB). PML4[511] queda en `0x4003`, PDPT[510] en `0x5003` y la PD de `0x5000` repite esa RAM en `0xFFFFFFFF80000000`. La pila pasa a `0xFFFFFFFF80090000` (la página física `0x90000`) y el salto al kernel es `jmp rax` a `0xFFFFFFFF80400000`: un salto relativo no entra en 32 bits. El kernel, si CPUID dice que hay NX, parte las dos páginas de 2 MiB en 4 KiB, prende EFER.NXE y CR0.WP, y quita de la tabla baja las páginas de la imagen. El detalle está en [docs/nx.md](docs/nx.md) y [docs/higher-half.md](docs/higher-half.md). El número de unidad del BIOS queda en `0x0500`.

El número de sectores del kernel no está fijo en el fuente. `stage2.lap` tiene el marcador `dw 0; // KERNEL_SECTORS`. `make` copia el archivo a `build/stage2.lap` y escribe ahí `ceil(kernel.bin / 512)`. Ese número es el total. La etapa 2 lo parte en paquetes de 128 sectores: un INT 13h con offset 0 no puede pasar de 64 KiB, porque el offset es de 16 bits. Cada paquete usa el segmento `0x1000`, `0x2000`, … y el LBA que sigue. `>` en modo real ensambla `setg` (con signo); con un total de hasta 32767 el corte en 128 sigue valiendo. El tope de `make` es 512.

Desde SG-02 el tope ya no es la memoria convencional. La etapa 2 lee el kernel de a 128 sectores a un rebote en `0x10000` y copia cada trozo con INT 15h AH=87h a `0x400000`. Desde BOOT-02 el kernel vive en una región de `KERNEL_IMAGE_MIB` MiB (hoy 4: `0x400000`..`0x7FFFFF`, PD alta [2] y [3]); archivo + `.bss` tienen que caber ahí (la `.bss` no ocupa sectores: la pone a cero `_start`). `make` rechaza un `kernel.bin` de más de 8192 sectores o que con la `.bss` pase de `0x800000`, y la etapa 2 y el cargador UEFI vuelven a validar el tamaño al arrancar (`Kernel empty!` / `Kernel size!`; `uefi: kernel.bin empty` / `too large`). La imagen de arranque mide 9 + 8192 sectores. Con este kernel: 1082 de 8192 sectores usados (LBA 9..1090). Detalle, mapa de memoria y pruebas: [docs/higher-half.md](docs/higher-half.md).

En esta compilación (`copihue` v0.31.0, commit `495bb4b54d3fba77ed83aa51c0d2362ea9ebd621`, `wc -l` y `stat`):

| Archivo | Tamaño |
|---|---|
| `build/boot.bin` | 512 bytes, firma `55 aa`. El último byte distinto de cero antes de la firma está en el offset 168 |
| `build/stage2.bin` | 1789 bytes (cabe en 8 × 512) |
| `build/kernel.bin` | 514355 bytes → 1005 sectores (LBA 9..1013; EX-05). `make` suma 442484 bytes de `.bss` y el fin de imagen queda en `0x4e99a7` (tope `0x600000`) |
| `src/bootloader/boot.lap` | 70 líneas, ninguna `asm("...")` |
| `src/bootloader/stage2.lap` | 293 líneas, ninguna `asm("...")` |
| `src/kernel/copihue/*.lap` | 6265 líneas, ninguna `asm("...")`. `exec_img.lap` y `zone_img.lap` los genera `mkaxe.sh` y no entran en ese conteo. `hh.lap` son 256 de esas líneas y `nx.lap` son 678 |

`copihue --help` en v0.31.0 no tiene un `-D` ni otro modo de inyectar el conteo. Por eso lo sustituye el Makefile. El binario de la etapa 2 lleva el paquete `10 00 35 01 00 00 00 10 09 00 00 00 00 00 00 00`: 309 sectores (`0x0135`) desde LBA 9 hacia `0x1000:0`. 309 pasa de 128 dos veces, así que la etapa 2 manda 128, después 128 y al final 53. Una imagen armada aparte, con el conteo en 129 y seis sectores de cero al final, también llegó al prompt en un pin anterior: el segundo paquete no pisa el kernel. Esta corrida no repitió esa imagen. La imagen anterior, con el kernel todavía enlazado en `0x10000`, llevaba `10 00 24 01 …` (292 sectores, LBA 9..300).


Al arrancar, el kernel limpia la `.bss`, abre la consola VGA (el mismo texto sale por COM1), inicializa el asignador físico, carga su GDT e IDT, prende EFER.NXE y CR0.WP (`nx efer on`, `nx wp on`), retira la identidad de la imagen (`hh on text=0xffffffff80400000`), espera dos muestras del PIT y deja el shell `lapageria>`.

El shell responde a `help`, `echo`, `add`, `mul`, `clear`, `version`, `ticks`, `irqs`, `cr3`, `pf`, `nx`, `hh`, `pmm`, `user`, `sched`, `disk`, `fs`, `exec`, `zone`, `net`, `trace`, `ud2` y `reboot`. `nx` recorre el bit NX y W^X (ver [docs/nx.md](docs/nx.md)). `hh` comprueba que RIP y RSP están en la ventana alta, que `0x10000` ya no está presente y que un proceso de anillo 3 no lee ni escribe el kernel (ver [docs/higher-half.md](docs/higher-half.md)). `disk` ejercita el disco de datos (ver [docs/disco.md](docs/disco.md)). `fs` es el sistema de archivos copy-on-write (ver [docs/fs.md](docs/fs.md)). `exec` carga un ejecutable plano del disco (ver [docs/exec.md](docs/exec.md)). `make qemu-test` escribe los comandos con el `sendkey` del monitor de QEMU y lee COM1. Esa prueba no escribe `reboot` (reinicia la máquina) ni `clear`.

![Shell de LapageriaOS en QEMU](docs/copihue-shell.png)

<video src="docs/lapageriaos-demo.mp4" controls width="720"></video>

Consola `lapageria>` en QEMU: la imagen se construye con `make` y el shell muestra memoria, disco, zonas, trazas y red.

`sched` construye dos espacios de direcciones y no reutiliza el PML4 del bootloader. Cada proceso tiene su PML4, su PDPT y su PD. PD[0] apunta a la tabla baja de 4 KiB: ahí la imagen del kernel ya no está. PML4[256..511] apuntan a un solo PDPT de kernel, sin bit de usuario. Ese PDPT mapea los primeros 2 MiB en `0xFFFF800000000000` y, en el slot 510, la PD de `0x5000`, que es por donde el kernel corre en `0xFFFFFFFF80000000`. El proceso A tiene una página de usuario en `0x500000`. El proceso B no. `exit` devuelve al asignador las páginas de cada proceso y no libera el PDPT compartido. PML4[511] queda con el bit de acceso; la prueba enmascara ese bit al comparar la mitad compartida.

## UEFI, AHCI y NVMe (HR-01 y HR-02)

El camino BIOS + ATA PIO no cambia. Detalle, líneas de QEMU y lo que falta:
`docs/hr02-uefi-ahci.md` (y `docs/hr01-uefi-ahci.md`).

- **UEFI:** `make qemu-uefi-test` arranca en QEMU + OVMF un cargador en Copihue
  (`src/uefi/loader.lap`) que lee `kernel.bin` de la ESP, sale de los servicios de
  arranque y salta al kernel: banner, mapa de memoria, PIT y shell por PS/2. Solo
  probado en QEMU; **la pantalla no funciona** (VGA texto, no GOP). Disco bajo q35:
  ver HR-03 abajo. Sin firmware, el target falla con un
  mensaje claro (`OVMF_CODE=... OVMF_VARS=...` o `OVMF_BIOS=...`).
- **AHCI:** `ahci [lba]` lee un sector de un disco SATA por DMA (`-device ahci`) y
  `ahci w <lba> [patrón]` escribe uno y lo verifica. `make qemu-ahci-test` compara
  el CRC-32 con el del anfitrión y lee el archivo del disco tras escribir.
- **NVMe:** el comando `nvme` solo detecta el controlador.
- **Disco por AHCI (HR-03):** `blk.lap` tiene un backend (ATA o AHCI) y `disk` y `fs`
  pasan por él. Sin pedir nada elige el ATA (BIOS + IDE no cambia) y, si no hay
  IDE (q35), el primer disco SATA; `blk ahci` / `blk ata` fuerzan uno. `make
  qemu-ahci-fs-test` ejerce `disk` y `fs` sobre un SATA de datos y `make
  qemu-uefi-blk-test` lo mismo bajo UEFI sin IDE (SKIP si no hay OVMF). Un
  sector por comando, sin NCQ ni interrupciones. Detalle: `docs/hr03-ahci-blk.md`.

## Qué comprueba `make qemu-test`

Los textos exactos están en `tests/qemu_shell_test.sh`. La prueba exige:

- el PIT avanza unas 100 ticks por segundo (dos muestras al arrancar, y `ticks` sigue creciendo en el shell);
- `echo`, `add`, `mul`, `version`, `help` y un comando desconocido;
- la IRQ1 del teclado, y `cr3` del bootloader (`0x1000`, con el bit de acceso en PML4 y PDPT);
- un `#PF` de anillo 0 en `0x200000` que reserva un marco, lo pone a cero y reanuda;
- `nx`: `nx efer on` y `nx wp on` al arrancar; un fetch a datos con el bit 4 del error (`0x11`), una escritura en `.text` (`0x03`), dos procesos que mueren al ejecutar pila y datos (`0x15`) con `nx ok sched` en medio, y una auditoría `wx=0` sin páginas de 2 MiB (`leaves=981 code=37 nx=944` en esta imagen);
- `hh`: RIP y RSP en `[0xFFFFFFFF80000000, 0xFFFFFFFF80600000)`, un `#PF` de anillo 0 al leer el rebote de la etapa 2 ya retirado en `0x10000` (error 0, CR2 `0x10000`), un proceso que lee y otro que escribe `0xFFFFFFFF80400000` (errores con bits de presente y de usuario; el de escritura también el de escritura) con `hh ok sched` en medio, y la misma auditoría `wx=0`;
- el resumen E820 y el asignador (`pmm`, `pmm high`);
- `user`: el syscall imprime `user ok`, la lectura de `0x10000` desde anillo 3 produce `#PF` con `err=0x4` (el rebote de la etapa 2 ya no está en la identidad; el bit de usuario queda y el de presente no), el kernel escribe `user blocked` y vuelve al shell;
- `sched`: dos PML4 distintos, la mitad alta compartida, `alias ok` dos veces, `pf-cross` de lectura y de escritura, `getpid 1` y `getpid 2`, letras `a`/`b` intercaladas, al menos un cambio por el PIT y uno por `yield`, y `exit` devolviendo todas las páginas contadas;
- `disk`: en el esclavo IDE, `ata ok`, `blk ok` y `blk corrupt detected`, en ese orden (un byte del sector de datos pisado con el driver, sin pasar por `blk`);
- `fs`: formatea, escribe `a` como `v1`, saca el snapshot `s1`, reescribe `a` como `v2`, lee `v2` en vivo y `v1` desde `s1`, hace rollback de otro archivo y un archivo de 600 bytes. Apaga QEMU, abre el mismo `build/data.img` y vuelve a leer. Después pisa un bloque de `a`: tiene que salir `fs corrupt detected` y `s1` sigue en `v1`;
- `exec`: después del `fs`, `exec plant` escribe en el disco el programa `hola` (cabecera `AXE1`), `malo` (magic malo) y `gordo` (tamaño 65535). `exec hola` imprime `desde disco` y `exec ok`. `exec noesta` imprime `exec fail 7`. `exec malo` imprime `exec bad magic`. `exec gordo` imprime `exec bad size`. `fs corrupt hola` y otro `exec hola` imprimen `exec corrupt` y no vuelven a imprimir `desde disco`;
- programas de varias páginas (`make qemu-big-test`, `tests/qemu_big_test.sh`; también en `make qemu-test`): `exec bigplant` escribe `grande` (AXE2 de 3 páginas más bss) y cuatro cabeceras malas. `exec grande` imprime `big ok` (lee el patrón de sus páginas de datos, la bss en cero, escribe y lee de vuelta la segunda página, y usa las syscalls 6 y 7 con la página de E/S en `0x410000`) y devuelve 10 páginas. `exec grandew` (texto de 2 páginas) muere por escribir en una página de solo lectura (`#PF`, err 7) y el shell sigue. Las cabeceras malas dan `exec bad size` / `exec bad entry`. `exec2 grande hola` corre un AXE2 y un AXE1 a la vez. `zone exec` de `grande` en una zona de 16 páginas no deja fugas; en una de 8 da `zone fail 6` sin dejar páginas tomadas. Los 16 ataques de anillo 3 de `tests/qemu_shell_test.sh` y las pruebas de zonas siguen pasando;
- AXE2 armado por el compilador (EX-05: `copihue --flat 0x400000 --axe2 --sizes`; `scripts/mkaxe.sh -a` valida la cabecera y deja el `.lap`) y ataques de anillo 3 contra él (`make qemu-axe2-test`, `tests/qemu_axe2_test.sh`; también en `make qemu-test`, junto a `make mkaxe-test`, que prueba el empaquetador en el anfitrión sin QEMU): `exec axe2plant` escribe `pag2`, `atk2` y `atk2w`. `exec pag2` (dos páginas de texto, la segunda con una función `align(4096)` que corre en `0x401000`, y una página con los `let` con valor y la bss detrás, todo de `src/user/pag2.lap`) imprime `pag2 ok` tras leer los marcadores que vienen del archivo, escribir la página de datos y la bss, llamar a esa función (la dirección donde corre sale de `lea rax, [rel $]`) y usar la página de E/S; devuelve 9 páginas. `exec hdrcheck` estropea la cabecera de `pag2` en 29 casos (uno válido más: entrada en la segunda página de texto) (tamaños, memoria fuera de 1 a 16 páginas, texto que pasa de la imagen, entradas fuera del texto, reservado, magic, archivo corto) y el validador los rechaza; los bordes válidos pasan. `atk2` hace un ataque por corrida en una zona: escribir el texto, ejecutar datos, bss, página de E/S, pila y página pedida con la syscall 8, leer o escribir fuera de sus páginas, desbordar la pila, kernel, tablas, dirección no canónica, y escribir la segunda página de `atk2w` (texto de 2 páginas). Cada uno mata solo al proceso y no deja fugas. Punteros malos contra una syscall que escribe se niegan con `-14` y los rangos válidos que cruzan de página funcionan. Desde EX-03 hay una página de guarda sin mapa (`0x411000`) entre la E/S y la pila: la prueba desborda la pila por recursión y exige que el `#PF` caiga en `0x411xxx` (no en la E/S), toca la guarda (leer, escribir, ejecutar), pone `rsp` en la guarda y bajo la E/S, y con `exec2 atk2 pag2` (en los dos órdenes) comprueba que muere solo `atk2`: `pag2` dice `pag2 ok`, devuelve sus 9 páginas y el shell responde. Un marco local de más de 4 KiB (`atk2 y`, `let b: [u8; 8192]`) ya no salta la guarda: desde Copihue v0.44.2 (EX-06) el prólogo sondea la pila de a una página, el `#PF` cae en `0x411xxx` antes de que corra el cuerpo y la prueba lo exige. Los 16 ataques de AXE1 de `tests/qemu_shell_test.sh` siguen pasando y desde EX-03 también corren solos en `tests/qemu_atk1_test.sh` (`make qemu-atk1-test`, también en `make qemu-test`), que acepta `QEMU_EXTRA`; `make qemu-stab-test` repite las dos baterías de ataques 6 veces con `-icount shift=7` y 6 sin icount;
- Guarda de pila en un AXE1 (EX-04): la E/S queda sola en `0x401000`, la pila va en `0x40F000` (tope `0x410000`) y `0x40E000` no tiene mapa. `tests/qemu_atk1_test.sh` corre los 16 ataques de siempre (17 desde VM-01, con `hlt` desde anillo 3: `#GP` con código 0) más 4 contra la guarda (recursión sin fin, leer la guarda, `push` con `rsp` en ella y, desde EX-07, un marco local de 8 KiB que con el sondeo de Copihue v0.44.2 cae en `0x40Exxx`) y comprueba con `exec2 zatk hola` (en los dos órdenes) que el desborde mata solo a `zatk` mientras `hola` termina y devuelve sus 7 páginas. Un AXE1 cuesta ahora 7 páginas (antes 6);
- Retransmisión rápida de TCP con pérdida real (EX-04, `make qemu-fast-test`, `tests/qemu_fast_test.sh`): `tcpsnd` manda 32 KiB en trozos de 256 al host, el TCP del invitado pierde el segmento 20 (`tcp fault txdrop 20 1`) y la prueba exige los datos íntegros, `fast +1`, `rtos +0` (ni un vencimiento del timer), `retx +1`, un solo `tcp-retx` con `b 0` en las trazas y, con `tcpdump`, 3 ACK repetidos del host en la captura antes del reenvío. Acepta `QEMU_EXTRA`; `make qemu-stab-test` la repite 6 veces con `-icount shift=7` y 6 sin icount;
- Pérdida de varios segmentos dentro de una ráfaga de TCP (EX-05, `make qemu-burst-test`, `tests/qemu_burst_test.sh`; también en `make qemu-test` y en `make qemu-stab-test`): en un solo QEMU, cinco corridas de `tcpsnd` (32 KiB en 128 trozos de 256). La de referencia no pierde nada y mide con `tcp fault left` cuántos segmentos con datos salen (128; todos los contadores en 0). Después `txdrop 20 2` (dos seguidos), `txdrop 20 1 4` (el 20 y el 24), `txdrop 40 4` (cuatro seguidos) y `txdrop 20 1 10` (a más de un MSS) exigen los datos íntegros en el host, `fast` +1 (+1 o +2 en el último, que entra dos veces en recuperación), `rtos +0`, `fdrop` = segmentos perdidos, `retx` entre 1 y los perdidos (un reenvío manda hasta un MSS de datos contiguos: 1460 bytes cubren unos 5 trozos de 256; con huecos a más de un MSS son 2) y tantos `tcp-retx` en las trazas como `retx`, todos con `b 0`. La última pierde los dos últimos segmentos: detrás del hueco no sale nada, no hay 3 ACK repetidos y la recuperación tiene que ser por el timer (`fast +0`, `rtos` >= 1). `tcp fault txdrop K C G` pierde además el G-ésimo segmento después de la tanda. Acepta `QEMU_EXTRA`;
- Página de guarda bajo la pila en las demos `user`, `hh`, `nx` y `sched` (EX-05): E/S en `0x401000`, `0x40E000` sin mapa y pila en `0x40F000` (tope `0x410000`), como los AXE1 de `exec`. `nx ok guard`, `user ok guard` y `sched ok guard` salen tras mirar las hojas de las tablas del proceso y leer de verdad `0x40E000` desde el kernel con esas tablas (#PF de página no presente, cr2 `0x40E000`). `hh` suma un desborde de pila en anillo 3 (`push` en bucle): `hh ok guard err=0x00000006 cr2=0x0040exxx`, el #PF cae en la guarda, muere solo ese proceso y no hay fugas. Lo exige `tests/qemu_shell_test.sh` (`make qemu-shell-test`);
- `ud2` levanta `#UD` en anillo 0 con una sonda (EX-15, `ud_run` en `idt.lap`): el manejador imprime `exception: vector 6 #UD invalid opcode rip=0x...` (el RIP del `ud2`, en 64 bits), vuelve al comando, que repite `ud2 ok vec=6 rip=...`, y el shell sigue. Un `#UD` de anillo 0 sin la sonda sigue en `cpu_fault` (imprime y detiene). De anillo 3, la misma línea va justo antes de `user killed ... vec=6` y muere solo el proceso;
- Procesos (etapa 4, `make qemu-fork-test`, `tests/qemu_fork_test.sh`; también en `make qemu-test`): fork con copia en escritura (syscall 29; COW-01: las páginas de usuario se comparten con un contador de referencias por marco y la primera escritura copia), exec desde anillo 3 (30), wait (31) y exit con código, con zombis. `fork plant` escribe `fork`, `fwait`, `fexec` y `fhijo`; la prueba exige que el hijo vea 0 y una copia, que el padre vea el pid del hijo y su página sin cambios, el código 7 por `wait` (en `rdx`: `let (pid, code) = syscall2(31, pid, flags)`, desde PIN24; en todo error `rdx` = -1), cada error con su código (`FORK_E_*`, `EXEC_E_*`, `WAIT_E_*`), fork con el pool vacío (`fork nomem`) y con la cuota de zona llena, y el pool del PMM igual antes y después. Ocho ranuras de proceso (SCHED). Ver [docs/exec.md](docs/exec.md);
- Copia en escritura (COW-01, `make qemu-cow-test`, `tests/qemu_cow_test.sh`; también en `make qemu-test`): fork comparte cada página de usuario (refcount por marco en `pmm.lap`, `PTE_COW` = bit 9 en la hoja, solo lectura en padre e hijo) y el #PF de escritura copia la página (o la vuelve escribible si queda una sola referencia). La copia se cobra a la cuota de la zona: sin cuota, `cow deny ... why=quota` termina solo al que escribe. La prueba (programas `cow` y `cowq`) exige que tras fork no se dupliquen marcos hasta escribir (syscall 35 `mem_stat`, solo la zona global), el aislamiento en las dos direcciones, la cuota al copiar, fork múltiple y anidado, y 0 marcos fugados. Ver [docs/exec.md](docs/exec.md), «Copia en escritura».
- `zone`: después de soltar `malo`, `gordo` y `hola`, planta `ztest` y crea las zonas `a` (prefijo `za`, 12 páginas) y `b` (prefijo `zb`). `zone exec a ztest` imprime `zone fs ok`, `zone fs denied`, `zone fs denied create`, `zone syscall denied`, `zone syscall flood denied`, `zone quota ok`, `zone quota hold` y `zone escape denied`. El archivo queda como `zan`. Las dos líneas `zone mem` coinciden. `niega=64`, `fuga=5` y `max=12`. Además `zone create` inválidos y una zona de 1 página (`zone fail 6`) sin filtrar memoria (SG-01 parte 1). Ver [docs/zonas.md](docs/zonas.md);
- ZONAS-01 (`tests/qemu_zones_test.sh`, en `make qemu-test`): manifiesto, `zone create`/`boot`/`halt`/`list`, tope total de CPU (`cputot`), syscall 32 (`zctl`), códigos 30–59, -13 (ruta fuera de la raíz) y -42 (cuota), y `fs append`. 13 `ok` más (285 en total sobre PIN24). Ver [docs/zonas.md](docs/zonas.md);
- ZONA-PERSIST-01 (`tests/qemu_zpersist_test.sh`, `make qemu-zpersist-test`, en `make qemu-test`): tres arranques de QEMU sobre el mismo disco. El primero crea pz (cuota, procs, cpu, cputot, máscara, IP, programa), escribe un archivo en su raíz, `zone save` y `zone autoboot pz on`; el segundo la carga sola, la arranca en segundo plano y lee ese archivo, con `zone show` igual al de antes; el tercero, con autoboot en 0, no la arranca. Una zona no lee ni escribe `/etc/zonas` (-13, -7), `base=/etc/zonas` da 77, y cada manifiesto malo da su código (69 a 75, 79, 49 con syscall 23 o 24) sin crear la zona. `zone unsave` con `fs rollback`. Ver [docs/zonas.md](docs/zonas.md);
- OBS-02 (`tests/qemu_obs02_test.sh`, `make qemu-obs02-test`, en `make qemu-test`): historial del shell en un anillo fijo de 16 líneas (`history`, `history clear`, sin duplicado consecutivo) y flechas arriba/abajo del teclado PS/2 (`E0 48` / `E0 50`) que recorren el historial: `sendkey up` + `ret` por el monitor de QEMU vuelve a correr el comando anterior. `top` muestra en una pantalla ticks, marcos libres/total, zonas y procesos vivos, una fila por zona (estado, procesos, páginas/cuota, cuota de disco) y una por proceso (pid, zona, estado, ticks), también con zonas en segundo plano bajo `LK_ZONE` sin `shell busy` ni deadlock. Cada argumento inválido de `history`, `top` y `uptime` tiene su error. Ver [docs/trace.md](docs/trace.md);
- FS-04 (`tests/qemu_fs04_test.sh`, `make qemu-fs04-test`, en `make qemu-test`): `fs cp <origen> <destino>` copia un archivo (también de 14 KiB con indirecto) con bloques e inodo propios en un solo commit, reemplaza un destino archivo y no toca el origen ni los snapshots; `fs mv` mueve o renombra un archivo o un directorio con contenido entre subdirectorios sin copiar datos, en **un solo commit del superbloque** (la generación sube 1; se lee del `data.img`); `fs rm -r` con un snapshot encima libera solo lo no compartido y el snapshot queda intacto (`fs diff`, `fs rollback`). Cada rechazo tiene su código (`fs cp fail <n> <motivo>` o `fs mv fail ...`: 7, 11, 14, 21–23, 30–38, 40–44, 6) y no publica nada: ni árbol a medias ni bloques filtrados. Ver [docs/fs.md](docs/fs.md);
- FS-05 (`tests/qemu_fs05_test.sh`, `make qemu-fs05-test`, en `make qemu-test`): `fs send <snap> <ruta>` escribe el árbol entero de un snapshot (directorios anidados y vacíos, archivos vacíos, contenidos exactos) como un flujo binario `LFS5` con CRC32 IEEE de la cabecera y de punta a punta, en un archivo del fs y en un commit; `fs recv <ruta> <snap>` valida todo el flujo (cabecera, versión, largo, CRC, estructura, bloques libres) **antes** de asignar nada y lo arma en bloques nuevos como snapshot en **un solo commit**; si falla a mitad no publica y recarga el superbloque (sin bloques huérfanos). Tras `fs recv`, `fs diff s1 s2` da 0 cambios (contra un snapshot recibido compara archivos por contenido), `fs snap` lo lista (`origen=recv`), `fs scrub` sale limpio y todo sigue tras reiniciar QEMU. Un byte cambiado en la cabecera, el payload o el CRC da 64, la magia 60, la versión 61, truncado 62, malformado 63; cada causa tiene su código (`fs send|recv fail <n> <motivo>`: 50–72) y ninguna publica. Ver [docs/fs.md](docs/fs.md);
- FS-06 (`tests/qemu_fs06_test.sh`, `make qemu-fs06-test`, en `make qemu-test`): `fs send -i <base> <snap> <ruta>` manda solo las diferencias (`+`, `M`, `-`, `T` archivo<->directorio) como un flujo `LFS5` incremental (flags 2) con el nombre y la **huella** de la base (CRC32 del árbol entero; `fs huella <snap>`) en una cabecera de 60 bytes con su CRC32 y un CRC32 IEEE de punta a punta. `fs recv` reconoce el tipo de flujo, valida cabecera, CRC, que la base exista y tenga esa huella exacta y cada operación contra la base **antes** de asignar nada, y arma el snapshot sobre una copia COW de la base (lo que no cambió comparte bloques) en **un solo commit**. En la prueba, el incremental mide 298 bytes contra 20777 del flujo entero y necesita 20 bloques contra 73; `fs diff s2 s3` da 0, la huella de s3 es la de s2, `fs scrub` sale limpio y todo sigue tras reiniciar QEMU. CRC de la cabecera incremental 76, CRC final 64, truncado 62, base inexistente 73, huella distinta 74, operaciones malformadas 75; ninguno publica. `fs send` sin `-i` no cambia. Ver [docs/fs.md](docs/fs.md);
- ZONA-QUOTA-01 (`tests/qemu_zquota_test.sh`, `make qemu-zquota-test`, en `make qemu-test`): cuota de bloques en disco por zona (`zone dquota <nombre> <bloques>`, 0 = sin tope). Con cuota 6, fsw (modo `q`) escribe un archivo que entra justo y el siguiente da -122 (`ZONE_E_DQUOTA`) con `niega` y un `zone-deny` `b` = 6, sin tocar el archivo anterior ni el disco (`fs scrub` limpio). `zone save` guarda `dquota=6`; tras reiniciar QEMU sobre el mismo disco la cuota vuelve (`zone ls`, `fs stat`) y se sigue aplicando; subirla o ponerla en 0 deja pasar la escritura. Manifiestos sin `dquota` (los de antes) cargan sin cuota; un valor malo da 80. Ver [docs/zonas.md](docs/zonas.md);
- SMF-01 (`tests/qemu_smf01_test.sh`, `make qemu-smf01-test`, en `make qemu-test`): supervisión y reinicio automático de zonas al estilo de Solaris SMF. `zone policy <nombre> never|on-failure|always [max]` (max_restarts 0..64, 3 por defecto): con on-failure 2, una zona cuyo programa (falla) muere por un #PF se reinicia sola 2 veces y a la tercera pasa a `maintenance` (`restarts=2/2`, `last_exit=270` en `zone stat`, `zone ls` y `zone list`, y `zone-state` 2 → 6 en el trazador); también en segundo plano y sin tocar el teclado. `zone boot` sobre `maintenance` da 88 y `zone clear` la deja `defined` con `restarts=0` (89 si no estaba en `maintenance`). `exit(0)` con on-failure no reinicia, y `zone halt` nunca reinicia, ni con always. `zone save` guarda `restart=` y `max_restarts=` y vuelven tras reiniciar QEMU; los manifiestos de antes cargan con never y 3. Un código por hecho: 30, 50, 86, 87, 88, 89. Ver [docs/zonas.md](docs/zonas.md);
- ZONA-SVC-01 (`tests/qemu_zonasvc01_test.sh`, `make qemu-zonasvc01-test`, en `make qemu-test`): hasta 4 servicios (programas) por zona con manifiesto, todos en la misma zona y con sus cuotas e IP. `service=<prog>` (repetible) en el manifiesto de `zone create` y `zone svc add|del|list <zona> [prog]` en el shell; `zone boot` (primer plano o `bg`), `autoboot`, la syscall 32 y el reinicio de SMF-01 lanzan todos, y si uno no se puede armar (96 más servicios que `procs=`, 51, 55...) se retiran los demás sin fugas de procesos ni marcos. La prueba corre gasta y gastb a la vez en una zona (`ps`, `zone svc list`, `zone stat ... svcs=2 vivos=2`), `zone halt` los retira a los dos sin fuga (`fork free` igual), `cputot=` retira a todos, y tras reiniciar QEMU la zona vuelve sola con sus dos servicios (`service=` en `/etc/zonas`, dentro del CRC). Una zona de un solo programa queda byte a byte igual. Un código por hecho: 30, 50, 47, 90 a 97. Ver [docs/zonas.md](docs/zonas.md);
- APIC-01 (`tests/qemu_apic01_test.sh`, `make qemu-apic01-test`, en `make qemu-test`, por BIOS y por UEFI con OVMF): el Local APIC del procesador de arranque se detecta (CPUID hoja 1 EDX bit 9, IA32_APIC_BASE con el bit 11), su página (`0xfee00000` en QEMU) se mapea con PWT y PCD y sin bit de usuario, el SVR queda en `0x1ff` y el timer, calibrado contra 10 ticks del PIT (divisor 16, `init_cnt` ~620000 cuentas por 10 ms en QEMU), corre periódico en el vector 0x40 (EOI) con el espurio en 0xFF (sin EOI); la IDT pasa a 256 entradas. `apic` muestra estado, base, APIC ID, versión, max LVT, SVR, `init_cnt` y los contadores vivos; la prueba ve `lapic_ticks` subir al ritmo del PIT entre dos `apic`, también con procesos de anillo 3 (el manejador conmuta a CR3 `0x1000` para el EOI), y `apic foo` da `apic fail 1 args`. El PIT y el 8259 siguen igual. Ver [docs/apic.md](docs/apic.md);
- MEM-SEC-01 (`tests/qemu_memsec01_test.sh`, `make qemu-memsec01-test`, en `make qemu-test`, por BIOS y por UEFI con OVMF): seguridad de memoria estilo OpenBSD. EFER.NXE y CR0.WP activos en los dos arranques (`memsec` los lee en vivo: `nxe=1 wp=1 wx=on`); el mapeador niega toda hoja W+X con `MAP_E_WX` (`map_in` y `protect_in`, sin tabla ni hoja nueva, `wx_map_denied` + 1) y nunca mapea la guarda de la pila (`MAP_E_GUARD`); todos los procesos de usuario (exec, fork, exec desde anillo 3, demos) tienen una guarda sin hoja bajo la pila (`0x40E000` en AXE1, `0x411000` en AXE2, `proc_guard`). El `#PF` de anillo 3 se clasifica por el código de error, CR2 y la hoja en `nx`, `wx`, `guard` u `other`, cada clase con su contador, y el proceso muere solo (`memsec kill kind=...`). Syscall 36 `mem_map(va, prot)`: RW+NX, RX o R; W+X da -90. Los programas `msnx` (ejecuta su pila), `mswx` (escribe su `.text`), `msguard` (desborda la pila, en el hijo de fork y en el padre) y `msmap` (pide W+X y la guarda) mueren o fallan con el código exacto y el shell sigue; `memsec test-wx-map` prueba el rechazo en anillo 0 y `memsec foo` da `memsec fail 2 unknown`. Contra `25745ba` falla (`memsec` no existe). Ver [docs/memsec.md](docs/memsec.md);
- ACPI-01 (`tests/qemu_acpi01_test.sh`, `make qemu-acpi01-test`, en `make qemu-test`, por BIOS con `-smp 1` y `-smp 2` y por UEFI con OVMF y `-smp 2`): el kernel encuentra el RSDP (BIOS: `"RSD PTR "` alineado a 16 en el primer KiB de la EBDA y en `0xE0000..0xFFFFF`; UEFI: el cargador lo busca por el GUID de ACPI 2.0, con ACPI 1.0 de respaldo, en la ConfigurationTable y lo deja en un bootinfo en `0x81C0`), valida checksums (20 bytes, extendido con revisión >= 2, y la suma de cada tabla), firmas y longitudes de la RSDT/XSDT y la MADT, mapeadas solo lectura en una ventana de 32 páginas, y parsea la MADT: `lapic=0xfee00000`, `PCAT_COMPAT`, 1 o 2 CPUs (`apic_id` 0 y 1), el I/O APIC en `0xfec00000` con GSI base 0 y 5 ISO (IRQ 0 -> GSI 2). `acpi` lo muestra; `acpi foo` da `acpi fail 1 args`; `acpitest` corre 27 tablas corruptas (checksum, firma, length, subentradas de length 0, cortas o fuera de la tabla) por el mismo parser, y cada una da su propio estado. Ver [docs/acpi.md](docs/acpi.md);
- SHELL-PREEMPT (`tests/qemu_shellpreempt_test.sh`, en `make qemu-test`): httpd contesta 200 durante `rep` de comandos reales (fs, zone list, ps, disk rd; no spin); dos zonas y el shell escriben el fs a la vez sin corrupción (byte a byte y `fs scrub`); `regs` en 0 tras esperar un candado; `cputot` con el shell ocupado; bordes con un candado tomado (cputot, fallo de anillo 3, `zone halt` de un proceso que espera). Ver [docs/zonas.md](docs/zonas.md);
- RED-04 (`tests/qemu_red04_test.sh`, `make qemu-red04-test`, en `make qemu-test`): dos zonas con httpd en segundo plano y tráfico del host mientras el shell corre `net ping`, `net arp`, `net|udp|tcp stat`, `udp plant` y un `rep` de red sin `shell busy`; `net`, `net up/down/hold`, `udp|tcp test` y `tcp fault` siguen exclusivos; `lock hold net` hace esperar a las syscalls de red; `zone halt` de una zona que espera `LK_NET` y un zred que lo espera y sale con exit lo dejan libre (`bug=0`, `viejos=0`, `desorden=0`); `net live`, `trace count` y el pcap cuadran. Ver [docs/red.md](docs/red.md);
- HTTP-02 (`tests/qemu_http02_test.sh`, `make qemu-http02-test`, en `make qemu-test`): `/www/index.html` y `/hola.txt` exactos; `/zonas` y `/fs` con los datos de `zone ls` y `fs stat`, sin que `/www/zonas` o `/www/fs` los tapen; 404, 403 (directorio) y 500 (CRC malo) distintos; 26 rutas malas (`..`, `//`, `\`, `%2e`, NUL, control...) dan 400 sin fuga de `/etc/zonas`; una zona sin la 33 da 403 en archivos y una con `syscalls=...,33` ve solo su `/zonas/<nombre>/www`; `/zonas` y `/fs` 403 fuera de la global. Ver [docs/red.md](docs/red.md);
- HTTP-03 (`tests/qemu_http03_test.sh`, `make qemu-http03-test`, en `make qemu-test`): httpd concurrente con `accept()` + `fork()`. Un cliente lento que retiene la conexión 4 s no detiene a otro que pide `/`, `/zonas` y `/hola.txt` (200 con el cuerpo exacto en menos de 2 s cada uno); 6 `curl` a la vez dan 200; rutas malas 400, directorio 403, inexistente 404; tras la ráfaga y al salir httpd, `ps` sin zombis, `net socks` en cero, los marcos libres de `/estado` y `fork cow` iguales a los de antes y `lock` limpio; en una zona en segundo plano con la 29 y la 31, lo mismo mirado desde el shell; con `procs=1`, fork da -43 y httpd atiende en línea. Contra `8707278` falla (el segundo cliente queda detrás del lento). Ver [docs/red.md](docs/red.md);
- SCHED (`tests/qemu_sched_test.sh`, en `make qemu-test`): httpd en una zona en segundo plano contesta 200 durante `spin 600`; dos procesos CPU-bound avanzan los dos; `cputot` detiene una zona durante `spin`; tabla de procesos llena (-41, 66, -66, 67) y `procs=`; wait bloqueante sin otro proceso listo (y sus bordes). Ver [docs/zonas.md](docs/zonas.md);
- ZONAS-IP (`tests/qemu_zoneip_test.sh`, en `make qemu-test`): una IP por zona, dos zonas con httpd en el 80 a la vez (curl a cada IP por `hostfwd`), -99/-101/-1/-100 distintos, bordes de `ip=` (60, 61, 62), códigos 52, 53, 54, 57 y 58, `zone boot <nombre> bg` y `zone halt` desde el shell con la zona en marcha, ARP y origen de cada zona en el pcap. Ver [docs/zonas.md](docs/zonas.md);
- ZONA-NET-01 (`tests/qemu_zonanet01_test.sh`, `make qemu-zonanet01-test`, en `make qemu-test`): IP exclusiva por zona con `zone ip <nombre> [a.b.c.d|off]`, en zonas con manifiesto y sin él. Cada falla con su código: 30 zona inexistente, 85 la global, 60 mal formada, 62 reservada, 61 duplicada, 63 argumento de más, 84 zona en marcha (no se cambia en caliente). Dos zonas con `zeco` en el mismo puerto UDP y la global con un socket del kernel (`udp kbind`): lo que va a `10.0.2.21` lo contesta solo esa zona y sale de esa IP en el pcap, y así para `10.0.2.22` y `10.0.2.15`; ARP solo por IP vivas; `zone save` y un reinicio real restauran la IP; un manifiesto guardado sin `ip=` carga sin IP. Ver [docs/zonas.md](docs/zonas.md) y [docs/red.md](docs/red.md);
- RED-05 (`tests/qemu_red05_test.sh`, `make qemu-red05-test`, en `make qemu-test`): fork hereda los sockets UDP y TCP del padre con conteo de referencias. Un servidor `accept()` + `fork()` (`rsrv`) atiende 3 clientes seguidos y 3 a la vez: el padre cierra la conexión heredada y sigue aceptando, el hijo cierra el escuchador heredado sin cortárselo al padre, contesta y cierra. Un socket UDP en padre e hijo (`rudp`) sigue andando hasta que cierran los dos (`-98` mientras uno lo tiene). 24 ciclos de fork con close, salida, `#PF` y exec sin fugas (`rciclo`), y el tope de 6 referencias: fork da -45 y deshace lo sumado. En una zona con IP exclusiva el hijo hereda zona e IP (`rzona`) y un hijo que se pasa a otra zona con un socket heredado no recibe ni manda por él (-99, `net ip drop`; `rsalta`). `net socks` muestra las cuentas (sin fugas: todo en 0). Ver [docs/red.md](docs/red.md);
- `net`: con `-nic none -netdev user,id=n0 -device e1000,netdev=n0`, el kernel pide ARP a `10.0.2.2` (`net arp ok`), manda ICMP echo a esa puerta (`net ping ok`) y descarta una trama cuyo largo IP no cabe en el buffer (`net drop ok`). Si QEMU no tiene esa red, el script falla al tiro y no espera el ping. Ver [docs/red.md](docs/red.md);
- `trace`: los contadores de `#PF` y de `switch` coinciden con lo que imprimió `sched` (`trace counters ok`); `exec hola` con `sys-enter` y `sys-exit` deja las syscalls de «desde disco» en orden y con pid 1 (`trace syscall ok`); apagadas, otro `exec hola` no graba (`trace off ok`); `pit` llena el anillo, cuenta perdidos y el shell sigue (`trace overflow ok`). Ver [docs/trace.md](docs/trace.md).

En QEMU 8.2.2, con el pin v0.31.0 y la imagen sin NX (red, trazas y zonas), `make qemu-test` terminó en 0. El script imprimió: ticks 100 → 200 en 935 ms, ticks 200 → 417, `keyboard IRQ count=151`, `cr3=0x1000 pml4=0x2023 pdpt=0x3023`, `e820 n=7`, `pmm free=32480 base=0x0000000000100000 end=0x0000000007fe0000`, `gdt ok`, `pmm ok, high page 0x00201000`, letras `babababababa`, `round-robin timer=29 yield=4`, `exit freed 7+6 pages, pmm back to 32473`, `trace counters ok`, `ata ok, blk ok, blk corrupt detected`, `trace syscall ok`, `trace off ok`, `exec desde disco, missing, bad magic, bad size, corrupt`, `zone fs, denied, syscall, quota mem 32473, escape`, `net arp, ping, drop`, `trace overflow ok`, `ud2 -> #UD`, y después del segundo arranque con el mismo `data.img` la línea `fs persist v2, snap v1, corrupt detected`. `version` coincidió con la palabra `Copihue`. `strings` de `kernel.bin` muestra `LapageriaOS 0.8 - kernel written in Copihue v0.31.0`. El conteo del timer y el orden de las letras dependen del tiempo; el test no los fija más allá de lo dicho arriba. `gdt ok`, el PIT, la IRQ1, el `#PF`, el `#UD`, el round-robin y la zona salen después de `lgdt(&gdtr)`, `lidt(&idtr)`, `save_context(&shell_ctx)` y `restore_context(&shell_ctx)`.

El humo de 10 segundos de ese pin (`timeout 10 qemu-system-x86_64 -drive format=raw,file=build/lapageriaos.img -display none -no-reboot -serial file:…`, sin disco de datos y sin `-cpu qemu64`) salió con código 124: el proceso seguía vivo. La serie mostró `e820 n=7`, las siete entradas, `pmm free=32480 base=0x0000000000100000 end=0x0000000007fe0000`, `gdt load`, `gdt ok`, `timer: ticks=100`, `timer: ticks=200` y `lapageria>`. Esa corrida no escribe comandos. No se probó `reboot`, `clear`, el teclado a mano en `make qemu`, TCP, UDP, AHCI, NVMe, el bit NX ni un kernel enlazado en la mitad alta.

En QEMU 8.2.2, con el pin v0.29.4, `-cpu qemu64` y la imagen NX de esa rama (red, trazas y zonas), `make qemu-test` terminó en 0. El script imprimió: ticks 100 → 200 en 1037 ms, ticks 200 → 418, `keyboard IRQ count=151`, `cr3=0x1000 pml4=0x2023 pdpt=0x3023`, `e820 n=7`, `pmm free=32480 base=0x0000000000100000 end=0x0000000007fe0000`, `ok   nx fetch=0x00000011 write=0x00000003 user=0x00000015 audit wx=0 leaves=513 code=35 nx=478`, `pmm ok, high page 0x00201000`, letras `baabaabababb`, `round-robin timer=28 yield=4`, `exit freed 7+6 pages, pmm back to 32472`, `trace counters ok`, `ata ok, blk ok, blk corrupt detected`, `trace syscall ok`, `trace off ok`, `exec desde disco, missing, bad magic, bad size, corrupt`, `zone fs, denied, syscall, quota mem 32472, escape`, `net arp, ping, drop`, `trace overflow ok`, `ud2 -> #UD`, y después del segundo arranque con el mismo `data.img` la línea `fs persist v2, snap v1, corrupt detected`. `version` coincidió con la palabra `Copihue`. El conteo del timer y el orden de las letras dependen del tiempo; el test no los fija más allá de lo dicho arriba.

El humo de 10 segundos de esa rama (`timeout 10 qemu-system-x86_64 -cpu qemu64 -drive format=raw,file=build/lapageriaos.img -display none -no-reboot -serial file:…`, sin disco de datos) salió con código 124: el proceso seguía vivo. La serie mostró `e820 n=7`, las siete entradas, `pmm free=32480 base=0x0000000000100000 end=0x0000000007fe0000`, `nx efer on`, `nx wp on` y `lapageria>`. Esa corrida no escribe comandos. No se probó `reboot`, `clear`, el teclado a mano en `make qemu`, TCP, UDP, AHCI, NVMe ni un kernel enlazado en la mitad alta.

En la imagen anterior (v0.31.0 y NX, kernel todavía enlazado en `0x10000`), tres `make qemu-test` seguidos terminaron en 0. Los tres imprimieron `ok   nx fetch=0x00000011 write=0x00000003 user=0x00000015 audit wx=0 leaves=513 code=35 nx=478`, `keyboard IRQ count=151`, `cr3=0x1000 pml4=0x2023 pdpt=0x3023`, `e820 n=7`, `pmm free=32480`, `gdt ok`, `pmm ok, high page 0x00201000`, `exit freed 7+6 pages, pmm back to 32472`, `zone fs, denied, syscall, quota mem 32472, escape`, `net arp, ping, drop`, `trace overflow ok`, `ud2 -> #UD` y `fs persist v2, snap v1, corrupt detected`. Los ticks 100 → 200 tardaron 935 ms, 934 ms y 946 ms; la muestra siguiente fue 416, 418 y 419. Las letras fueron `abbaababbaab`, `babababababa` y `abababababba`. El round-robin fue `timer=38`, `27` y `29`, las tres con `yield=4`. El humo de 10 s de esa imagen salió 124 y mostró `nx efer on`, `nx wp on` y `lapageria>`, sin la línea `hh on`.

En esta imagen (v0.31.0, NX y la mitad alta), tres `make COPIHUE=/tmp/copihue qemu-test` seguidos en QEMU 8.2.2 terminaron en 0. Los tres imprimieron `ok   nx fetch=0x00000011 write=0x00000003 user=0x00000015 audit wx=0 leaves=981 code=37 nx=944` y `ok   hh rip rsp low=#PF user wx=0 leaves=981 code=37 nx=944`. También coincidieron `keyboard IRQ count=151`, `cr3=0x1000 pml4=0x2023 pdpt=0x3023`, `e820 n=7`, `pmm free=32480`, `gdt ok`, `pmm ok, high page 0x00201000`, `exit freed 7+6 pages, pmm back to 32471`, `zone fs, denied, syscall, quota mem 32471, escape`, `net arp, ping, drop`, `trace overflow ok`, `ud2 -> #UD` y `fs persist v2, snap v1, corrupt detected`. Los ticks 100 → 200 tardaron 935 ms, 938 ms y 1035 ms; la muestra siguiente fue 415, 419 y 418. Las letras fueron `babababababa`, `abbababababa` y `babababababa`. El round-robin fue `timer=25`, `33` y `27`, las tres con `yield=4`. `strings` de `kernel.bin` muestra `LapageriaOS 0.8 - kernel written in Copihue v0.31.0`. `version` coincidió con `Copihue`. El binario de `copihue` fue el de ese commit, compilado aparte; esta sesión no corrió el `make` que clona `build/copihue`.

El humo de 10 segundos de esta imagen (`timeout 10 qemu-system-x86_64 -cpu qemu64 -drive format=raw,file=build/lapageriaos.img -display none -no-reboot -serial file:…`, sin disco de datos) salió con código 124: el proceso seguía vivo. La serie mostró `e820 n=7`, las siete entradas, `pmm free=32480 base=0x0000000000100000 end=0x0000000007fe0000`, `gdt load`, `gdt ok`, `nx efer on`, `nx wp on`, `hh on text=0xffffffff80400000`, `timer: ticks=100`, `timer: ticks=200` y `lapageria>`. Esa corrida no escribe comandos. No se probó `reboot`, `clear`, el teclado a mano en `make qemu`, TCP, UDP, AHCI ni NVMe. `get_e820` escribe el token en `ebx`, sin copia. El detalle de lo que todavía deja `ebx` modificado está en [docs/PEDIDOS_COPIHUE.md](docs/PEDIDOS_COPIHUE.md).

## Cómo compilar y probar

Hacen falta `make`, `gcc`, `git`, `nasm`, `qemu-system-x86_64` y `socat`. `nasm` lo invoca `copihue --boot` y `copihue --flat`. `ffmpeg` solo entra si se pide una captura (`tests/qemu_shell_test.sh imagen --screenshot salida.png`).

```bash
# Debian/Ubuntu
sudo apt-get install build-essential nasm qemu-system-x86 socat git

make all          # build/lapageriaos.img; la primera vez clona y compila Copihue
make qemu         # QEMU en curses. El shell lee el teclado PS/2
make qemu-test    # arranque mudo y comprobaciones por serie
make debug        # igual que qemu, esperando gdb en tcp::1234
make clean        # borra build/
make help
```

`scripts/run_lapageriaos.sh` es un atajo de `make qemu`.

La consola serie repite el texto de VGA. Con `-display none -serial stdio` se ve el registro de arranque. Las teclas de esa terminal no llegan al shell: el shell lee el controlador PS/2. Para escribir comandos a mano hace falta la pantalla de QEMU (`make qemu`). `make qemu-test` inyecta las teclas con `sendkey`.

```bash
qemu-system-x86_64 -cpu qemu64 -drive format=raw,file=build/lapageriaos.img -display none -serial stdio
```

`make qemu`, `make debug` y `make qemu-test` agregan el disco de datos. El arranque solo, como el humo de CI, no lo necesita: sin ese drive (y sin un disco SATA) el comando `disk` imprime `ata fail 1` y vuelve al prompt.

```bash
qemu-system-x86_64 -cpu qemu64 -drive format=raw,file=build/lapageriaos.img \
    -drive file=build/data.img,format=raw,if=ide,index=1 \
    -display none -serial stdio
```

El compilador está fijado en el Makefile (`COPIHUE_COMMIT ?= v0.45.52`, commit `d0befa304020b221c74d2904a754f7f24415c2cf`), repositorio `https://github.com/ipenas-cl/copihue.git`). `make` lo construye en `build/copihue`. Para un binario ya compilado:

```bash
make COPIHUE=/ruta/al/copihue all
```

`make debug` abre el mismo QEMU y espera un gdb en `tcp::1234`. La imagen es un binario plano, sin tabla de símbolos ELF.

CI (`.github/workflows/ci.yml`), en cada pull request: instala `nasm`, `qemu-system-x86` y `socat`, ejecuta `make all`, arranca la imagen 10 segundos con `-cpu qemu64` (el proceso tiene que seguir vivo) y ejecuta `make qemu-test`.

`scripts/pre-commit.sh` repite esas comprobaciones. `scripts/release.sh MAYOR.MENOR` ejecuta `make all` y `make qemu-test` y actualiza `VERSION` y el Makefile. No crea commits, etiquetas ni hace push.

## Estructura

```
Makefile                      all, qemu, qemu-test, debug, clean, help
VERSION                       0.8
LICENSE                       MIT
CHANGELOG.md
.github/workflows/ci.yml
src/bootloader/boot.lap       etapa 1, 512 bytes, carga la etapa 2
src/bootloader/stage2.lap     etapa 2 en 0x8200: A20, E820, modo largo, lectura del kernel, bootinfo en 0x81C0
src/kernel/copihue/
  kernel.lap                  raíz: import de los módulos, _start, banner, PIT, shell
  console.lap                 texto VGA y COM1
  keyboard.lap                PS/2 en IRQ1
  idt.lap                     IDT (256 entradas), PIC, PIT, excepciones
  apic.lap                    Local APIC: CPUID, IA32_APIC_BASE, MMIO sin caché, SVR, timer calibrado (comando apic, APIC-01)
  acpi.lap                    ACPI: RSDP (EBDA/ROM o bootinfo de UEFI), RSDT/XSDT y MADT validadas (comandos acpi y acpitest, ACPI-01)
  pmm.lap                     bitmap E820, alloc y free
  paging.lap                  mapas de 4 KB y #PF de demanda en anillo 0
  gdt.lap                     GDT, TSS, ltr, vuelta del #PF de anillo 3
  sched.lap                   PML4 por proceso, round-robin, write/getpid/yield/exit
  usermode.lap                iretq, syscall, programa de anillo 3
  nx.lap                      EFER.NXE, partición de las dos páginas de 2 MiB, comando nx
  hh.lap                      RIP/RSP altos, identidad retirada, comando hh
  memsec.lap                  W^X: clasificación del #PF de anillo 3 (nx, wx, guard), syscall 36 mem_map y comando memsec (MEM-SEC-01)
  ata.lap                     ATA PIO, canal primario, esclavo, LBA28
  blk.lap                     bloques de 512 B con CRC-32 en otro sector
  fs.lap                      directorios, archivos de hasta 72 KiB, snapshots, diff, uso y scrub (copy-on-write)
  exec.lap                    exec: AXE1 (una página) y AXE2 (1 a 16 páginas) del disco a un PML4 nuevo
  zone.lap                    zonas: cuota, máscara, raíz propia (/zonas/nombre) y tope de procesos
  zman.lap                    zonas con manifiesto: create, boot, halt, list, syscall 32 (ZONAS-01)
  zpersist.lap                manifiestos guardados en /etc/zonas: save, unsave, load, autoboot (ZONA-PERSIST-01)
  net.lap                     e1000, ARP, IPv4 e ICMP
  trace.lap                   sondas estáticas y anillo de eventos
  ahci.lap                    AHCI: lee y escribe un sector SATA por DMA (comando ahci, HR-01/HR-02); backend de blk.lap (HR-03)
  nvme.lap                    NVMe: solo detección del controlador (comando nvme, HR-01)
  shell.lap                   editor de línea y comandos
src/uefi/loader.lap           cargador UEFI en Copihue: lee kernel.bin de la ESP, ExitBootServices y salta al kernel (HR-02); RSDP de ACPI en el bootinfo (ACPI-01)
src/uefi/pe.asm               envoltorio PE32+ del cargador (BOOTX64.EFI)
src/user/hola.lap             programa de anillo 3 que imprime «desde disco»
src/user/zona.lap             programa de prueba de la zona `a`
src/user/grande.lap           programa de varias páginas (AXE2): lee y escribe sus páginas de datos
src/user/pag2.lap             AXE2 de tres páginas que arma el compilador (copihue --axe2): texto en dos páginas (función align(4096)), datos y bss de sus `let`
src/user/atk2.lap             ataques de anillo 3 contra un AXE2 (datos y bss de sus `let`, copihue --axe2)
src/user/msnx.lap             MEM-SEC-01: ejecuta su pila (también mswx: escribe su .text; msguard: desborda la pila hasta la guarda; msmap: syscall 36 con W+X)
src/user/tcpsnd.lap           emisor TCP de 32 KiB en trozos de 256 (prueba de retransmisión rápida)
src/user/rsrv.lap             servidor TCP accept() + fork() de RED-05 (net plant; también rudp, rciclo, rzona y rsalta)
tests/qemu_shell_test.sh
tests/qemu_big_test.sh        programas de varias páginas (make qemu-big-test)
tests/qemu_axe2_test.sh       AXE2 del compilador y ataques contra un AXE2, con la guarda de la pila (make qemu-axe2-test)
tests/qemu_atk1_test.sh       ataques de anillo 3 contra un AXE1 y su guarda de pila, aparte del shell test (make qemu-atk1-test)
tests/qemu_fast_test.sh       retransmisión rápida de TCP con pérdida real (make qemu-fast-test)
tests/qemu_burst_test.sh      pérdida de varios segmentos en una ráfaga de TCP (make qemu-burst-test)
tests/repeat.sh               repite una prueba N veces en paralelo, con -icount shift=7 o sin icount (make qemu-stab-test: ataques AXE2 y AXE1, retransmisión rápida y pérdida en ráfaga)
scripts/chksizes.sh           compara la salida de copihue --sizes con lo esperado (pag2 y atk2)
tests/mkaxe_test.sh           scripts/mkaxe.sh en el anfitrión (make mkaxe-test)
tests/qemu_ahci_test.sh       AHCI (CRC de lectura contra gzip, escritura verificada en el anfitrión), nvme none/found y ATA intacto (make qemu-ahci-test)
tests/qemu_http02_test.sh     httpd: /www, /zonas, /fs y rutas malas 400 (make qemu-http02-test, HTTP-02)
tests/qemu_http03_test.sh     httpd concurrente con accept() + fork(): cliente lento, ráfaga, sin zombis ni fugas, zonas (make qemu-http03-test, HTTP-03)
tests/qemu_fs03_test.sh       fs diff (+ - M T), fs snap del y fs stat de uso por vivo, snapshots y zonas (make qemu-fs03-test, FS-03)
tests/qemu_fs04_test.sh       fs cp (chico y con indirecto), fs mv atómico entre directorios, fs rm -r con snapshot, cuota y un código por causa (make qemu-fs04-test, FS-04)
tests/qemu_fs05_test.sh       fs send y fs recv: flujo LFS5 con CRC32, diff en 0, corrupción, truncado, malformado, un código por causa y dos arranques (make qemu-fs05-test, FS-05)
tests/qemu_fs06_test.sh       fs send -i y fs recv incremental: +, M, -, T, COW sobre la base, huella, corrupción, truncado, base inexistente o distinta y dos arranques (make qemu-fs06-test, FS-06)
tests/qemu_obs02_test.sh      history, flechas arriba/abajo por sendkey, anillo de 16 y top con una zona en segundo plano (make qemu-obs02-test, OBS-02)
tests/qemu_zquota_test.sh     cuota de disco por zona (zone dquota), -122, persistencia y reinicio (make qemu-zquota-test, ZONA-QUOTA-01)
tests/qemu_zonanet01_test.sh  IP exclusiva por zona (zone ip), códigos, aislamiento UDP y ARP en pcap, persistencia y reinicio (make qemu-zonanet01-test, ZONA-NET-01)
tests/qemu_red05_test.sh      sockets heredados en fork con refcount: accept+fork, UDP compartido, ciclos sin fugas, tope -45, zonas y pcap (make qemu-red05-test, RED-05)
tests/qemu_smf01_test.sh      supervisión y reinicio automático de zonas (zone policy|clear|stat), maintenance, persistencia (make qemu-smf01-test, SMF-01)
tests/qemu_zonasvc01_test.sh  varios servicios por zona (zone svc, service=), arranque y halt de todos, cuotas, persistencia y reinicio (make qemu-zonasvc01-test, ZONA-SVC-01)
tests/qemu_apic01_test.sh  Local APIC, timer del LAPIC calibrado contra el PIT y apic, BIOS y UEFI (make qemu-apic01-test, APIC-01)
tests/qemu_memsec01_test.sh  NXE, WP, W^X en el mapeador, guardas, #PF clasificado (nx, wx, guard) y memsec, BIOS y UEFI (make qemu-memsec01-test, MEM-SEC-01)
tests/qemu_acpi01_test.sh  RSDP, RSDT/XSDT y MADT, acpi y acpitest, BIOS -smp 1/2 y UEFI -smp 2 (make qemu-acpi01-test, ACPI-01)
tests/qemu_ahci_fs_test.sh    disk y fs sobre el disco SATA por blk, elección de backend y fallo limpio (make qemu-ahci-fs-test, HR-03)
tests/qemu_uefi_blk_test.sh   bajo UEFI (q35, sin IDE) disk y fs por AHCI; exige OVMF (make qemu-uefi-blk-test, HR-03)
tests/uefi_pe_test.sh         comprobación estática del PE32+ del cargador UEFI (make uefi-pe-test)
tests/qemu_uefi_test.sh       el kernel arranca por UEFI en QEMU con OVMF (make qemu-uefi-test; necesita firmware)
docs/hr01-uefi-ahci.md        HR-01: qué arranca por UEFI, AHCI y NVMe, qué falta y cómo probarlo
docs/hr02-uefi-ahci.md        HR-02: UEFI que carga el kernel, AHCI con escritura, qué falta y cómo probarlo
docs/hr03-ahci-blk.md         HR-03: AHCI detrás de blk (disk y fs sobre SATA, también bajo UEFI), cómo elegir backend, qué falta
docs/acpi.md                  ACPI-01: bootinfo, RSDP por BIOS y UEFI, validación de RSDT/XSDT y MADT, estados, acpi y acpitest
docs/disco.md                 layout del disco de datos
docs/fs.md                    sistema de archivos copy-on-write
docs/exec.md                  ejecutables planos AXE1 y AXE2, distribución de memoria de usuario y el comando exec
docs/zonas.md                 zonas, prefijo de archivos y cuota de páginas
docs/red.md                   e1000, ARP e ICMP en la red de usuario
docs/nx.md                    bit NX, W^X y el comando nx
docs/higher-half.md           mapa de la mitad alta y el comando hh
docs/PEDIDOS_COPIHUE.md       arreglos que el compilador todavía no tiene
scripts/run_lapageriaos.sh
scripts/pre-commit.sh
scripts/release.sh
scripts/mkaxe.sh              cabecera AXE1 o AXE2 (-d datos, -b bss) y bytes embebidos, sin Python
scripts/record_demo.sh        regenera docs/lapageriaos-demo.mp4 (bash, make, ffmpeg)
docs/copihue-shell.png
docs/lapageriaos-demo.mp4
```

`make` compila `src/kernel/copihue/kernel.lap`. Ese archivo importa el resto, en el orden de `COPIHUE_KERNEL_SRC`, y Copihue los junta en un solo espacio de nombres. `build/` no se versiona.

## Hoja de ruta

El estado de cada etapa es el de la imagen que arranca `make qemu-test`.

### 1. Arranque y consola — en la imagen

Dos etapas en Copihue, modo largo, kernel en Copihue, VGA y COM1, shell con los comandos de arriba. En v0.31.0, `boot.lap` y `stage2.lap` no tienen `asm()`: los segmentos, `jmp`, los stores con ancho, `lodsb`, `rep_stosd`, `cld()`, `pushfd` / `popfd` y `push` / `pop` están en el lenguaje. El lazo que parte el kernel en paquetes de 128 sectores también. `clear_df` es `cld()` antes de `lodsb` y de `rep_stosd`. `check_long_mode` sigue con `pushfd` / `popfd` para probar el bit ID. En el kernel no queda `asm()`: `save_context` guarda el marco de `sched_go` y de `enter_user`, `restore_context` vuelve al shell, y el PIT y el `#PF` usan el puntero al marco. La red, las trazas, las zonas, el sistema de archivos y `exec` tampoco agregan `asm()`. `dq page + 3` ensambla, pero las tablas tienen que quedar en la dirección física `0x1000`, fuera de esta imagen. La cuota de la zona guarda el -1 en un local de pila. El token de INT 15h vive en `ebx`: un `while`, un `if` y un `+` de `bits 16` lo restauran. Un store cuya dirección no es número, registro o `reg±disp`, y un `lgdt` / `lidt` / `invlpg` cuyo puntero no es una etiqueta, todavía lo dejan modificado; `get_e820` no usa esos casos entre el `int 0x15` y el `if (ebx == 0)`.

### 2. Interrupciones y temporizador — en la imagen

IDT de 256 entradas (48 hasta APIC-01). Las excepciones de CPU 0–31 imprimen su nombre; `#PF` también imprime CR2. El PIC queda remapeado a los vectores 32–47. El PIT del canal 0 va a 100 Hz (`1193182/100`). El teclado usa IRQ1. La máscara del PIC maestro es `0xFC` (IRQ0 e IRQ1 abiertas). El esclavo queda enmascarado. El resto de líneas del maestro solo envía EOI. APIC-01 agrega el Local APIC (xAPIC): detectado por CPUID y IA32_APIC_BASE, mapeado sin caché y solo para anillo 0, habilitado por el SVR (espurio 0xFF) y con su timer calibrado contra el PIT, periódico a ~100 Hz en el vector 0x40; el PIT y el 8259 siguen siendo los que planifican y entregan teclado, red y disco (ver [docs/apic.md](docs/apic.md)). ACPI-01 lee y valida la MADT (CPUs, I/O APIC en `0xfec00000`, ISO) sin cambiar todavía el enrutamiento (ver [docs/acpi.md](docs/acpi.md)). `make qemu-test` comprueba que el PIT avanza unos 100 ticks por segundo y que las teclas `k`, `Shift+b` y `Shift+1` enviadas con `sendkey` aparecen en COM1 como `kB!` antes de Enter.

### 3. Memoria virtual — parcial, en la imagen

- Mapa E820 (como mucho 16 entradas) y un bitmap de marcos de 4 KB para la RAM tipo 1 usable, desde 1 MB y hasta 128 MB.
- Tablas del bootloader: CR3 en `0x1000`, PML4, PDPT y PD. `PD[0]` arranca como la página de identidad de 2 MB. Con NX el kernel la sustituye por 512 páginas de 4 KiB.
- `map_page` y `unmap_page` crean tablas de 4 KB. El código queda sin escritura. Datos, pilas, heap y `.bss` llevan el bit 63. La auditoría del comando `nx` exige cero páginas W+X.
- MEM-SEC-01: `map_in` y `protect_in` niegan toda hoja W+X con `MAP_E_WX`; cada pila de usuario tiene una guarda sin hoja (`proc_guard`) que no se puede mapear; el `#PF` de anillo 3 se clasifica en `nx`, `wx`, `guard` u `other` y `memsec` muestra estado y contadores ([docs/memsec.md](docs/memsec.md)).
- Un `#PF` de anillo 0 por página no presente, con dirección por debajo de 128 MB, asigna un marco, lo mapea con NX, lo pone a cero y reanuda.
- `user` marca el bit de usuario en PML4[0] y PDPT[0] del bootloader, mapea código ejecutable en `0x400000` y pila NX en `0x401000`.
- `sched` crea dos PML4 propios. La mitad alta es un PDPT compartido. La mitad baja es privada y usa la misma tabla de 4 KiB del primer 2 MiB.
- El kernel corre en `0xFFFFFFFF80000000`. La etapa 2 salta ahí con `jmp rax` y, al final de `nx_init`, la identidad de la imagen desaparece. La mitad baja de esa imagen queda libre para el anillo 3, que no tiene el bit de usuario sobre las páginas del kernel. El detalle está en [docs/higher-half.md](docs/higher-half.md). El bit NX sigue en la imagen; ver [docs/nx.md](docs/nx.md).

### 4. Procesos y syscalls — parcial, en la imagen

`user` entra una vez en anillo 3 (`user already` a la segunda). La GDT tiene segmentos de usuario, un TSS de 104 bytes, `ltr`, `STAR`, `LSTAR`, `SFMASK` y `EFER.SCE`, más `iretq` a anillo 3 y `syscall` / `sysret`. El syscall 1 escribe un carácter. El syscall 2 escribiría `user leak` si esa lectura del kernel llegara a ejecutarse. El `#PF` de anillo 3 vuelve al shell por la pila `rsp0` (`0x86000`). El syscall de `user` usa otra pila (`0x81000`).

`sched` añade dos procesos. El PIT, cuando la interrupción viene de anillo 3, usa el `TSS.rsp0` de ese proceso. `yield` arma el mismo marco. Las llamadas son `write` (1), `getpid` (3), `yield` (4) y `exit` (5). `exit` cambia de CR3 y devuelve las páginas de ese proceso.

`exec nombre` lee un archivo AXE1 con `fs_read` (el CRC del bloque incluido), rechaza magic malo o tamaño de más, y copia el código a un PML4 nuevo del proceso 0. Lo corre el mismo planificador (`sched_go`); no se agregó `asm()`. `user` y `sched` siguen usando las funciones `naked` internas. El programa del disco es `src/user/hola.lap`.

Desde EX-01 `exec` también carga un AXE2: de 1 a 16 páginas de imagen desde `0x400000` (texto de solo lectura y ejecutable, datos y bss de lectura y escritura sin ejecución), la página de E/S sola en `0x410000`, una página de guarda sin mapa en `0x411000` (EX-03: un desborde de pila mata solo al proceso en vez de pisar la E/S), la pila en `0x412000` (tope `0x413000`) y las páginas de la syscall 8 desde `0x413000`. Un AXE1 sigue con su página de código en `0x400000` y los búferes de E/S en `0x401000`; desde EX-04 la pila ya no comparte esa página: va en `0x40F000` (tope `0x410000`) con una guarda sin mapa en `0x40E000`, y las páginas de la syscall 8 siguen desde `0x402000` pero llegan solo hasta `0x40D000`. Los búferes de las syscalls 6, 7 y 27 ya no son direcciones fijas del kernel: se buscan en la página de E/S del proceso (`uio_base`), y los rangos que un programa pasa al kernel se validan región por región. `src/user/grande.lap` es el programa de prueba (3 páginas más bss) y `tests/qemu_big_test.sh` lo corre en anillo 3, en `exec2` junto a un AXE1 y en zonas. Desde EX-02 `scripts/mkaxe.sh` también empaca un AXE2 (texto, `-d` datos y `-b` bss; un payload de más de 4080 bytes también pasa a AXE2) y el validador exige que los 8 bytes reservados de la cabecera valgan cero. Detalle y tablas en [docs/exec.md](docs/exec.md). La salida de los programas del disco sale por líneas enteras: dos procesos ya no mezclan palabras.

### 5. Disco y sistema de archivos — parcial, en la imagen

El arranque sigue leyendo la etapa 2 (8 sectores) y el kernel con INT 13h, de a 128 sectores; el conteo total lo calcula `make`. Imagen y `.bss` tienen que caber en la región de `KERNEL_IMAGE_MIB` MiB desde `0x400000` (BOOT-02; tope de `make`: 8192 sectores de archivo). El kernel trae ATA PIO del esclavo primario (LBA28: identify, leer y escribir un sector, con timeout) y bloques de 512 B cuyo CRC-32 vive en el sector de al lado. Encima hay un sistema de archivos copy-on-write con directorios, snapshots, rollback y `fs scrub`. FS-03 suma `fs diff <A> [B]` (estilo `zfs diff`: `+`, `-`, `M`, `T` por ruta, contra otro snapshot o el vivo), `fs snap del` y `fs stat` sin ruta (bloques del vivo, solo de snapshots y por zona de `/zonas`). FS-04 suma `fs cp` (copia de un archivo) y `fs mv` (mover o renombrar en un solo commit). FS-05 suma `fs send` y `fs recv` (un snapshot entero a un flujo con CRC32 y de vuelta a un snapshot nuevo, en un commit). FS-06 suma `fs send -i` (solo las diferencias con una base, identificada por su huella) y su `fs recv`, que comparte con la base lo que no cambió. El layout del disco está en [docs/disco.md](docs/disco.md) y el del sistema de archivos en [docs/fs.md](docs/fs.md). Desde HR-03 `blk` también puede ir por AHCI (disco SATA, un sector por comando; [docs/hr03-ahci-blk.md](docs/hr03-ahci-blk.md)). Sigue pendiente NVMe.

### 6. Red — parcial, en la imagen

`net` (no el arranque) habla con el e1000 de QEMU, un 82540EM. Hay
escaneo PCI por `0xCF8`/`0xCFC`, BAR0 en `0x10000000`, bus master, y
anillos DMA sacados del asignador, alineados y bajo 4 GiB. ARP de
`10.0.2.15` (pregunta y responde who-has), IPv4 con checksum e ICMP
echo. Polling del bit DD. Sin TCP ni UDP. El detalle está en
[docs/red.md](docs/red.md).

### 7. Zonas y observabilidad — parcial, en la imagen

`zone` aísla procesos con tope de páginas, máscara de syscalls (niega por defecto), prefijo de archivos y tope de procesos. La zona 0 es la global. Un proceso de una zona no ve, no señala ni traza a los de otra (`tests/qemu_iso_test.sh`), y el cambio de zona en cada cambio de contexto tiene su prueba (`tests/qemu_zswitch_test.sh`). El detalle está en [docs/zonas.md](docs/zonas.md).

Cuota de CPU por zona con tope duro (`zone cpu`, tarea ociosa cuando la zona acotada queda sola), `zone ls` con `cpu=<cuota>/20 tot=<ticks>` y administración completa de zonas documentada (`docs/zonas.md`, «Administración de zonas»). Prueba: `tests/qemu_cpu_test.sh`.

ZONAS-01: un manifiesto de texto crea, arranca, detiene y lista zonas
(`zone create`/`boot`/`halt`/`list`), con raíz propia, cuota de memoria y
tope total de CPU (`cputot`). La syscall 32 (`zone_ctl`) hace boot, halt y
consulta de estado desde la zona global (`zctl`). Ruta fuera de la raíz es
-13 y cuota -42, no el -1 genérico. `fs append` y `fs_clone_dir` (clon de
directorio sin copiar datos). Prueba: `tests/qemu_zones_test.sh`. Detalle en
`docs/zonas.md`.

ZONAS-IP: una IP por zona (modelo shared-IP de Solaris: una e1000, varias IP
locales). `ip=A.B.C.D` en el manifiesto (60 mal formada, 61 duplicada, 62
reservada; el 48 quedó retirado). ARP contesta por la IP de cada zona en
marcha; UDP y TCP entregan por (IP destino, puerto) y lo que sale lleva la
IP de la zona. Una zona sin IP no tiene red (-101), una IP ajena da -99.
`zone boot <nombre> bg` vuelve al prompt con la zona corriendo, y
`zone halt` la detiene desde el shell; dos zonas a la vez, cada una con su
httpd en el 80. Prueba: `tests/qemu_zoneip_test.sh`. Detalle en
`docs/zonas.md` y `docs/red.md`.

SCHED: planificador apropiativo. Con zonas en segundo plano el PIT reparte
la CPU por ronda entre las ranuras de proceso y el shell (quantum de 2
ticks): una zona con httpd contesta mientras el shell corre un comando largo
(`spin <ticks>`), y dos procesos que solo gastan CPU avanzan los dos (`ps`).
El shell cede la CPU solo en sus ventanas (la espera de una tecla y `spin`);
un proceso, solo en anillo 3. `cputot` detiene una zona aunque el shell esté
ocupado. 8 ranuras de proceso (`NPROC`), con sus pilas de anillo 0 en la
`.bss` y una guarda cada una; `procs=` en el manifiesto; tabla llena:
fork -41, `zone fail 66 tabla-llena`; `zone boot` sin bg con zonas en
segundo plano: 67. `wait` duerme aunque no haya otro proceso listo (tarea
ociosa, o el shell). Prueba: `tests/qemu_sched_test.sh`. Detalle en
`docs/zonas.md` («Planificador apropiativo») y `docs/exec.md`.

SHELL-PREEMPT: el PIT saca al shell en cualquier comando, no solo esperando
una tecla o en `spin`: httpd contesta y dos zonas escriben y releen el fs
mientras el shell corre `ls`, `cat`, `fs write`, `zone list`, `ps` o `disk
rd` en bucle (`rep <n> <cmd>[;...]`). Candados finos con dueño (`lock.lap`:
fs y disco, tablas de zonas y procesos, la línea de la consola y, desde RED-04,
la red); una syscall que necesita uno del shell espera sin girar y le da la
CPU al shell, que se la devuelve al soltarlo; los anillos del e1000, el PMM y
cada carácter de la consola van con IF = 0. Un retiro por `cputot` o por un
fallo de anillo 3 espera a que se suelten los candados. `lock` muestra el
estado y los bordes (`lock hold`, `lock run`). Prueba: `tests/qemu_shellpreempt_test.sh`. Detalle en
`docs/zonas.md` («Candados y shell apropiable»).

ZONA-PERSIST-01: los manifiestos de zona sobreviven al reinicio. `zone save
<nombre>` escribe `/etc/zonas/<nombre>` (un archivo normal de FS v2, con
snapshots y rollback; fuera de toda raíz de zona: una zona no lee ni cambia el
suyo), en texto versionado (`lzm=1`, campos fijos, `crc=` al final). Al
arrancar, el kernel carga las zonas guardadas y arranca en segundo plano las
que tienen `autoboot=1` (`zone autoboot <nombre> on|off`). `zone load`,
`zone unsave`, `zone disk` y `zone show`. Lectura estricta, un código por
hecho: E/S 69, sin cabecera 70, versión 71, truncado 72, corrupto 73, nombre
distinto 74, directorio 75, syscall prohibida (23, 24...) 49, sin FS v2 78.
Prueba: `tests/qemu_zpersist_test.sh` (tres arranques sobre el mismo disco).
Detalle en `docs/zonas.md` («Persistencia de manifiestos»).

ZONA-QUOTA-01: cuota de bloques en disco por zona, al estilo de `zfs set
quota`. `zone dquota <nombre> <bloques>` (0 = sin tope; solo la zona global)
fija el tope del árbol `/zonas/<nombre>`, contado como en `fs stat`. La
syscall 6 de la zona calcula antes de asignar nada cuánto crecería el árbol y,
si pasa, devuelve -122 (`ZONE_E_DQUOTA`), suma `niega` y deja `zone-deny` con
`b` = 6, sin tocar el archivo anterior. La cuota se ve en `zone ls`, `zone
dquota <nombre>` y `fs stat`, y viaja en el manifiesto (`dquota=`, opcional:
los de antes cargan sin cuota; un valor malo es 80). Prueba:
`tests/qemu_zquota_test.sh` (dos arranques sobre el mismo disco). Detalle en
`docs/zonas.md` («Cuota de disco»).

ZONA-NET-01: IP exclusiva por zona. `zone ip <nombre> [a.b.c.d|off]` (solo la
zona global) muestra, pone o quita la IP propia de una zona que ya existe,
con manifiesto o sin él (antes una zona sin manifiesto usaba siempre la de la
global). Las mismas pruebas que la clave `ip=` (60, 61, 62) y códigos propios
para la global (85) y para una zona en marcha (84: la IP no se cambia con
sockets vivos). ARP e ICMP contestan por la IP solo si está viva; un segundo
candado (`net_sock_zone_ok`) exige que el socket que recibe o manda sea de la
zona dueña de su IP; `net stat` lista las IP (`net ip`). `zone save` la guarda
(`ip=`) y un manifiesto guardado sin `ip=` carga sin IP. Prueba:
`tests/qemu_zonanet01_test.sh` (dos arranques sobre el mismo disco, pcap).
Detalle en `docs/zonas.md` («IP exclusiva con zone ip») y `docs/red.md`
(«IP exclusiva por zona»).

RED-05: fork hereda los sockets. Cada fd UDP y TCP del padre (también un
escuchador y una conexión aceptada) queda en el hijo con el mismo número y el
mismo socket, que cuenta sus referencias (`udp_ref`, `tc_ref`). `close` y la
muerte del proceso (exit, fallo, kill, `zone halt`) quitan solo la suya; el
socket se cierra de verdad con la última. Así anda el servidor clásico de UNIX
con `accept()` + `fork()`. Tope de 6 referencias por socket: fork da -45
(`FORK_E_SOCK`) y deshace lo que había sumado. El hijo queda en la zona del
padre con su IP; con varios dueños la entrega exige que todos sean de la zona
de la IP, y `recv`/`accept` dan -99 desde otra zona, como `send`. `net socks`
muestra las cuentas. Prueba: `tests/qemu_red05_test.sh`. Detalle en
`docs/red.md` («Sockets heredados en fork»).

SMF-01: supervisión y reinicio automático de zonas, al estilo de Solaris SMF.
`zone policy <nombre> never|on-failure|always [max]` fija la política de
reinicio y `max_restarts` (0..64, 3 por defecto). Cuando se va el último
proceso de una zona, el kernel anota `last_exit` y, si la política lo pide,
la reinicia desde un punto seguro (el mismo `zone boot` en primer plano, o el
shell esperando una tecla para las zonas en segundo plano, sin IRQ ni
candados); agotados los reinicios la zona pasa a `maintenance` y `zone boot`
da 88 hasta `zone clear`. `zone halt` nunca dispara un reinicio. `zone stat`
muestra estado, política, `restarts/max` y `last_exit`; `zone save` guarda
`restart=` y `max_restarts=` (opcionales: los manifiestos de antes cargan con
never y 3). Prueba: `tests/qemu_smf01_test.sh` (dos arranques sobre el mismo
disco). Detalle en `docs/zonas.md` («Supervisión y reinicio»).

ZONA-SVC-01: manifiestos multiprograma. Una zona con manifiesto declara hasta
4 servicios: el `program=` de siempre y otros con `service=` (repetible) o
`zone svc add`; `zone svc del` y `zone svc list` (pid y estado de cada uno)
completan la administración, con un código propio por hecho (90 a 97).
Arrancar la zona arma todos sus servicios de una vez, dentro de la misma
zona y con sus cuotas; si uno no se puede armar, ninguno queda. La zona sigue
`running` mientras le quede un proceso, `zone halt` los retira a todos y el
reinicio de SMF-01 los relanza a todos. `zone save` guarda los extra como
líneas `service=` solo si hay más de uno: los manifiestos de un programa no
cambian. Prueba: `tests/qemu_zonasvc01_test.sh` (dos arranques sobre el
mismo disco). Detalle en `docs/zonas.md` («Varios servicios por zona»).

RED-04: la red tiene su propio candado durmiente, `LK_NET`, y los comandos de
red ya no son exclusivos con zonas en segundo plano: `net ping`, `net arp`
(nuevos), `net|udp|tcp stat` y `udp|tcp plant` corren mientras las zonas
atienden su tráfico. Las syscalls de red (12..15, 17..22) lo toman al entrar y
lo sueltan al dormir en recv, accept o connect; ninguna IRQ lo toma. Orden
estricto `LK_FS` → `LK_ZONE` → `LK_NET` → `LK_CON` (`desorden=0` en `lock`).
Siguen exclusivos `net`, `net up`, `net down`, `net hold`, `udp test`,
`tcp test` y `tcp fault`. Prueba: `tests/qemu_red04_test.sh`. Detalle en
`docs/red.md` («Candado LK_NET»).

HTTP-02: httpd sirve archivos estáticos de `/www` (FS v2; `GET /` es
`/www/index.html` si existe) y dos páginas en vivo, `/zonas` y `/fs`, solo
para la zona global. Cada hecho con su código: ruta mala (`..`, `//`, `\`,
control, NUL, `%`, consulta en un archivo, demasiado larga) 400, directorio o
fuera de la global 403, no existe 404, error de disco 500. Una zona que pide
la 33 en su manifiesto lee solo su propia `/zonas/<nombre>/www`. Syscalls
nuevas 33 (`www_read`) y 34
(`obs`), con `LK_FS | LK_ZONE`. Prueba: `tests/qemu_http02_test.sh`. Detalle
en `docs/red.md` («HTTP-02»).

HTTP-03: httpd atiende cada conexión en un hijo de `fork` (`accept()` +
`fork()` sobre los sockets heredados de RED-05): el hijo cierra el escuchador,
contesta, cierra la conexión y sale con 0 (contestó) o 1 (sin petición); el
padre cierra su copia de la conexión y vuelve a `accept`. Recoge a los hijos
sin bloquear (`wait(-1, 1)`) antes de cada fork y cada segundo con hijos vivos,
y a todos antes de `httpd fin`; tope de 4 hijos vivos (bajo `SOCK_REFMAX`,
`NPROC` y los 8 TCB). Si fork falla, atiende en línea; en una zona sin la 31
(las de `zone create` y los manifiestos sin `29,31`) sigue una conexión a la
vez. `net socks` ya no cuenta `bad=8` en un arranque limpio (`tcp_reset` en
`kmain`). Prueba: `tests/qemu_http03_test.sh`. Detalle en `docs/red.md`
(«HTTP-03»).

OBS-02: historial del shell y `top`. Un anillo fijo de 16 líneas guarda los
comandos (`history`, `history clear`) y las flechas arriba/abajo del teclado
PS/2 (`E0 48` / `E0 50`, códigos internos `0x81` / `0x82`) lo recorren en la
línea. `top` imprime en una pantalla ticks, marcos libres/total, zonas y
procesos, con una fila por zona y una por proceso, copiados con IF = 0 bajo
`LK_ZONE`; sirve con zonas en segundo plano. Prueba:
`tests/qemu_obs02_test.sh`. Detalle en `docs/trace.md` («Historial y `top`»).

Falta de la etapa 7 (verificado contra el fuente de OB-03, nada de esto está en la imagen):

- Cuotas por zona de páginas, procesos, CPU y, desde ZONA-QUOTA-01, bloques en disco (solo en la syscall 6; no hay cuota de E/S). No hay de red (ancho de banda, sockets) ni de sondas de traza.
- La CPU se mide con a lo sumo dos procesos (`zone pair`) y el corte ocurre en el tick del PIT solo en anillo 3: un proceso dentro de una syscall puede pasarse un tick.
- La tabla de zonas vive en RAM; desde ZONA-PERSIST-01 los manifiestos guardados con `zone save` vuelven al reiniciar (`/etc/zonas`), pero el estado y los contadores no.
- Hasta 8 zonas, sin zonas anidadas ni migración de procesos entre zonas.
- El trazador es solo de la zona global (DTRACE-01): una zona no lee ni sus propios eventos ni las agregaciones (las syscalls 23, también las ops 9 y 10 de DTRACE-02, y 24 le dan -70). La vista por zona es `trace filter zone <n>` o `agg zone`/`agg pz` de `trace agg` desde el shell; no hay lectura delegada a una zona.
- EX-08 (Copihue v0.44.3): `zatk` sale de `copihue --flat 0x400000 --axe1` (idéntico al armado a mano; `mkaxe.sh -a` acepta AXE1 y AXE2) y `cal` (`exec cal`) prueba `const N` en `[T; N]` y `align(4096) let` en un AXE2 (datos en `0x401000`, bss en `0x402000`).
- EX-10 (Copihue v0.44.6): solo el pin (salta v0.44.5); trae `ms64 fn` para UEFI, aún sin usar. Kernel sin cambio: 535886 bytes, 1047 sectores.
- EX-11 (Copihue v0.44.7): solo el pin; trae `--flat ADDR --pic` (RIP-relative), aún sin usar. Kernel sin cambio: 535886 bytes, 1047 sectores; `stage2.bin` 1990 bytes.
- EX-12 (Copihue v0.45.1): solo el pin (salta v0.45.0). Trae struct por valor como retorno, `-> str`/`-> []T`, `str`/`[]T` como campo, y arreglos de corrupción de memoria con structs por valor; vuelve error de compilación varios patrones que antes compilaban mal. Ninguno aparece en el árbol y no hay arreglos locales de structs. `kernel.bin` y `stage2.bin` salen idénticos byte a byte a los de v0.44.7 (535886 bytes, 1047 sectores; 1990 bytes).
- EX-13 (Copihue v0.45.5): pin directo desde v0.45.1 (salta v0.45.2–v0.45.4). Trae control de límites en arreglos locales de structs y en campos `[T; N]`, copia completa de structs en asignaciones, tipo de argumento struct revisado al compilar, `let u = <struct>` sin tipo como error y error al devolver una dirección del frame. El árbol compila sin errores. `idt[n].campo = v` y `tr_ring[slot].campo = v` salen 4 bytes más largos por escritura y el texto del kernel pasaba de `0x80000` (+4 KiB, `stage2_big_test` sin trozo que comparar); `set_gate` y `trace_hit_z` toman `&idt[n]` / `&tr_ring[slot]` una vez y escriben con `->`. `kernel.bin` queda en 535886 bytes (1047 sectores) con 190 bytes de margen bajo `0x80000` (antes 7); `stage2.bin` 1990 bytes.
- EX-14 (Copihue v0.45.7): solo el pin, desde v0.45.6. v0.45.7 comprueba el índice de `a[i] = v` sobre un arreglo local (trap en hosted o con `--checked`; un índice constante fuera de rango no compila) y vuelve error indexar un struct que no es arreglo. El árbol compila sin cambios de código y nada se compila con `--checked` ni en hosted, así que no hay comprobación nueva en ningún binario: `kernel.bin` (553925 bytes), `stage2.bin` (1990), el cargador UEFI y los programas de usuario salen idénticos byte a byte a los de v0.45.6.
- Etapa 4 (Copihue v0.45.19): pin directo desde v0.45.9 (salta v0.45.10–v0.45.18). Ningún error de compilación nuevo en el árbol. Lo que cambia en el código generado: una lectura `*p` de un puntero angosto lee al ancho del tipo (antes `stage2` leía 32 bits de un `*u16` y luego recortaba, y `atk2`, `ataque` y `traza` leían 8 bytes de un `*u8`), y se quitan extensiones redundantes tras `& 255` / `& 0xFFFFFFFF`. En `parcpu`, `u8 - 48` ya no se recorta a 8 bits; el dígito ahora se ensancha a mano antes de restar (mismo binario). `kernel.bin` mide lo mismo (558118 bytes); `stage2.bin` 2521 bytes (antes 2518).
- PIN52 (Copihue v0.45.52): pin desde v0.45.51, sobre `d659d66` (ACPI-01) mergeado en la rama `pin-v0.45.50` (PR 103), sin errores ni avisos de compilación y sin cambios de código. Trae el mapa de `--flat` sin tope de 2048 etiquetas ni 64 secciones, `$` en el ensamblador propio, la sección vacía de `--flat --elf` fuera de imagen sin error falso y tablas de traits, métodos e `impl` dinámicas. `kernel.bin` (1209745 bytes), `stage2.bin` (2566), el cargador UEFI y los programas de usuario salen idénticos byte a byte a los de v0.45.51 sobre el mismo árbol; `.bss` 1190520 B, fin de imagen `0x64aa78`. Conserva el arreglo de la carrera de `tests/qemu_smf01_test.sh`.
- PIN51 (Copihue v0.45.51): pin desde v0.45.50, sobre `f6aa112` (FS-06), sin errores ni avisos de compilación y sin cambios de código del kernel. Trae `--flat` con `--sizes`, `--elf`, `--axe1` y `--axe2` desde el ensamblador propio, genéricos hasta 4096 copias por clase e inicializadores globales validados. Se corrige además la carrera de `tests/qemu_smf01_test.sh` con `gasta` tras `zone boot g bg` (2/2 `PASS: qemu_smf01_test` en local). `stage2.bin` 2490, `kernel.bin` 1187345 bytes, `.bss` 1186424 B, fin de imagen `0x643a78`.
- PIN50 (Copihue v0.45.50): pin desde v0.45.47 (salta v0.45.48 y v0.45.49), sin errores ni avisos de compilación y sin cambios de código. Todos los binarios (`boot.bin` 512, `stage2.bin` 2490, `kernel.bin` 1152964 bytes, cargador UEFI, programas de usuario e imagen de disco) son idénticos byte a byte a los de v0.45.47; los `-S` solo cambian la cabecera. Los `--flat` de 64 bits (programas de usuario y cargador UEFI) ya salen del ensamblador propio de Copihue, con los mismos bytes; el kernel sigue con `-S` + `nasm` (un `--flat` directo del kernel también da el mismo `kernel.bin`).
- PIN47 (Copihue v0.45.47): pin desde v0.45.44 (salta v0.45.45 y v0.45.46), sin errores de compilación. Se quita el `as u32` de `stage2.lap:277` (`cpuid()` es `u32` en bits 16/32 desde v0.45.45; mismos bytes). `stage2.bin` 2521 → 2490 bytes (`1 << 29` plegado a un `mov`, v0.45.46); `kernel.bin` sigue en 1015723 bytes y cambia 1 byte (`sar` → `shr` en `cr3_root`, `read_cr3()` es `u64` desde v0.45.47). `boot.bin`, cargador UEFI y programas de usuario idénticos.
- PIN29 (Copihue v0.45.29): pin desde v0.45.28, sin cambios de código. La regla nueva (un enum de una llamada guardado en un local o campo sin leerse antes de sobrescribirse, taparse o salir de su alcance) no alcanza al árbol, que no usa `enum`. Binarios idénticos byte a byte a los de v0.45.28; `make qemu-test` 300 `ok`.
- PIN28 (Copihue v0.45.28): pin desde v0.45.27. Arregla el bug AXE2: un `--axe2` sin `.data` ni `.bss` rellena la imagen con ceros hasta la página de texto (imagen = texto). Se quitó el rodeo de `src/user/fwait.lap` (el global `let child: i64 = 0;`); `fwait` es ahora un AXE2 sin datos y corre en QEMU. Con v0.45.27 ese `fwait` no se empaca (`mkaxe: ... texto de 4096 con imagen de 1652`) y, embebido sin validar, `exec fwait` da `exec bad size`.
- PIN27 (Copihue v0.45.27): pin desde v0.45.26, sin cambios de código. Las reglas nuevas del marco (`asm(...)` que lee `rbp`/`rsp`, `asm(...)` que mueve datos junto a una dirección del marco, `q - k`) no alcanzan al árbol: los `asm(...)` están solo en funciones `naked`, y `lgdt`/`lidt` son builtins. Binarios idénticos byte a byte a los de v0.45.26; `make qemu-test` 286 `ok`.
- PIN25 (Copihue v0.45.26; antes en este PR v0.45.25): pin desde v0.45.24, sin cambios de código. El epílogo de `syscall fn` pone en cero `rbx`, `rsi`, `rdi`, `r8`, `r9` y `r10` antes de `sysret`: anillo 3 ya no recibe lo que el cuerpo de la syscall dejó ahí (con v0.45.24 volvían centinelas del propio programa y, en wait, una dirección de la pila de syscall). `rdx` es el segundo valor de `sys_user`: el kernel lo pone en 0 salvo en wait. Prueba `regs` en `tests/qemu_fork_test.sh`. Los slots del marco en qwords enteros mueven el `DescPtr` local de `gdt_load` y `idt_init` de `rbp-26` a `rbp-32`, sin cambiar lo que se carga. v0.45.26 no cambia el código generado de este árbol (`-S` igual salvo la versión); no pone en cero los `xmm`, que vuelven a anillo 3 como los dejó el programa.
- PIN24 (Copihue v0.45.24): pin directo desde v0.45.19 (salta v0.45.20–v0.45.23). Ningún error de compilación y ningún cambio en el código generado (`-S` igual salvo la línea de versión). Trae el retorno doble de syscall: `let (a, b) = syscall2(nr, ...)` en anillo 3 y `syscall fn ... -> (i64, i64)` en el kernel. wait (31) lo usa: `wait(pid, flags)` da el pid en `rax` y el código en `rdx` (-1 en todo error); se quitó `ptr` (ver `docs/exec.md`).
- EX-09 (Copihue v0.44.4): `f(x)[0] = v` y `*f(x) = v` con `-> *volatile u32` emiten el store, y asignar a un no-lvalue es error de compilación; cierra el pedido de prioridad alta de HR-01 (`make copihue-gaps-test` ahora es una prueba de regresión). `ahci.lap` usa `ahci_m(off)[0] = v` en lugar de `ahci_mw`. Kernel: 535528 bytes, 1046 sectores. Ver `docs/PEDIDOS_COPIHUE.md`.
- Desde EX-06 el compilador (v0.44.2) también sondea la pila en los prólogos con marco de 4096 bytes o más (pedido EX-03 cerrado, ver `docs/PEDIDOS_COPIHUE.md`). Desde EX-05 el compilador emite el AXE2 completo (`--flat 0x400000 --axe2`: texto, `let` con valor como datos, `let` sin valor como bss) y acepta `align(N)`, así que `pag2` y `atk2` ya no armen páginas a mano. Falta lo que sigue siendo del lenguaje: el AXE2 de Copihue solo sale para `0x400000` y siempre con el layout de la imagen (no hay AXE1 con `--axe2`, así que los programas chicos de una página siguen por `mkaxe.sh` y su cabecera de 16 bytes); no hay forma de poner un `let` en una página o dirección dada (`pag2` direcciona la página de datos con constantes para probarla); y embeber en el kernel cuesta unos 5 bytes de kernel por cada byte no nulo del programa (las palabras en cero se saltan): al pasar `pag2` (ahora con texto de 2 páginas, 1136 escrituras) y `atk2` (795) al compilador el kernel creció de 493621 a 510005 bytes (+16384). `par` y `parcpu` siguen siendo dos programas, y `grande` arma su AXE2 en el kernel (`exec bigplant`). Ver `docs/PEDIDOS_COPIHUE.md`, EX-01, EX-02 y EX-05.
- Los ecos de RD-03 (`tests/qemu_tcp_test.sh`) siguen recuperando por el timer (`fast +0`): con respuestas de 1024 bytes y un búfer de envío de 4096 caben a lo más 4 segmentos en vuelo y uno perdido deja menos de 3 ACK repetidos. No hay Early Retransmit (RFC 5827) ni Limited Transmit (RFC 3042). Con segmentos chicos y una ráfaga la retransmisión rápida sí funciona (`tests/qemu_burst_test.sh`).

`trace` tiene veintiuna sondas estáticas y un anillo fijo de 1024 registros, con interruptor maestro, filtros por zona, pid y tipo que actúan antes de grabar, contadores separados (`rec`, `dropped`, `nested`, `filtered`) y `trace stat` (DTRACE-01, `tests/qemu_dtrace_test.sh`). DTRACE-02 suma agregaciones en vivo en la `.bss`, con el mismo candado del anillo: `trace agg` (conteos por sonda, por zona, por sonda y zona y `sys-enter` por syscall y zona), `trace agg hist` (histograma log2 de 24 cubos de la latencia de syscalls en ciclos de `rdtsc`, emparejada por ranura de proceso con una bandera explícita) y `trace agg clear` (vacía las agregaciones y no el anillo; `trace clear` vacía el anillo y no las agregaciones). Desde anillo 3, la syscall 23 op 9 lee una celda y op 10 vacía; una zona no global recibe -70 (`tests/qemu_dtrace2_test.sh`). Apagada, la sonda es un chequeo. El detalle está en [docs/trace.md](docs/trace.md). VGA sigue duplicada en COM1, con `ticks`, `kbd_irqs` (y `kbd_chars`, `kbd_lost`: caracteres que entraron a la cola del teclado y los perdidos por cola llena) y la línea de cada excepción.

Entrada en las pruebas (DTRACE-02): un `FAIL 'version' -> 'Copihue'` (el shell recibió `vesion`) no era del kernel. Faltaban 2 IRQ1 (`kbd_irqs 161` contra 163), el make y el break de una tecla: el `sendkey r` nunca llegó a QEMU. El `mon()` de las pruebas abría un socat por tecla e ignoraba un `connect(): Connection refused` del monitor de QEMU, que atiende a un cliente por vez. Ahora `tests/qemu_mon.sh` reintenta solo un connect rechazado y falla la prueba con cualquier otro error. `tests/qemu_dtrace2_test.sh` teclea ráfagas y tecleo anticipado bajo carga de interrupciones y exige 0 caracteres perdidos.

## Historial Tempo

El lenguaje Tempo, sus compiladores, los `.s` y `.inc` generados, el `link.ld` antiguo y el binario `tools/tempo_compiler` siguen en el historial de git. El commit anterior a esa limpieza es `355f4ec7438239f0062988512a5c9f585da8cc57` (punta de `cursor/copihue-v0.23-usermode-46c5` al abrir el cambio). Ahí puede crearse la etiqueta `legacy-tempo`. Este árbol no reescribe historia ni mueve `main`.

[LICENSE](LICENSE) es MIT y conserva el aviso de marca de Tempo.

## Autor

**Ignacio Peña Sepúlveda** ([@ipenas-cl](https://github.com/ipenas-cl))
