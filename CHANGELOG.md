# Changelog

Lapageria rosea es el nombre científico del copihue; antes AtomicOS.

Las notas de las versiones Tempo (hasta v5.2.2) están en el historial de git,
en el commit `355f4ec7438239f0062988512a5c9f585da8cc57`. La etiqueta propuesta
para ese commit es `legacy-tempo`.

## 0.8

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
