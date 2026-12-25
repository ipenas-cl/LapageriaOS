# Ejecutable plano

Lapageria rosea es el nombre científico del copihue; antes AtomicOS.

Un programa de anillo 3 es un archivo del disco de datos. La cabecera
mide 16 bytes y el código va justo después. Little-endian.

| Offset | Bytes | Contenido |
|---|---|---|
| 0 | 4 | magic `AXE1` (`41 58 45 31`) |
| 4 | 4 | tamaño del código, en bytes |
| 8 | 8 | punto de entrada, dirección virtual |

`Axe` mide 16. `axe_layout` exige `sizeof(Axe) == 16`, tamaño en 4
y entrada en 8. Un dword alto distinto de cero no cae en la página.

`exec` copia el código a `0x400000`, deja la E/S en `0x401000` y la pila en `0x40F000` (EX-04), en un PML4
nuevo (el mismo camino que `sched`: `build_proc` y `sched_go`). El
punto de entrada tiene que caer en esa página de código. El programa
vuelve al shell con el syscall 5 (`exit`). El syscall 1 escribe un
carácter, el mismo `write` de `user`.

El archivo no puede pasar de 4096 bytes (8 bloques). La cabecera ocupa
16, así que el código llega hasta 4080. Tamaño 0, tamaño mayor que
4080, tamaño mayor que los bytes leídos, magic distinto o entrada
fuera de la página: el shell imprime el error y sigue. No se cuelga.

| Línea | Causa |
|---|---|
| `exec fail 7` | el archivo no está |
| `exec fail N` | otro código de `fs_read` / `fs_write` (1..5 ATA y bloques, 6 sin espacio, 8 superbloque, 9 no cabe, 11 nombre) |
| `exec corrupt` | `fs_read` devolvió 5: magic, número o CRC del bloque |
| `exec bad magic` | los 4 bytes no son `AXE1` |
| `exec bad size` | cabecera corta, tamaño 0, más de 4080, o más largo que el archivo |
| `exec bad entry` | la entrada no cae en `0x400000` .. `0x400000+tamaño` |
| `exec ok` | el proceso hizo `exit` y volvió el shell |

## AXE2: programas de varias páginas (EX-01)

Un AXE1 es una sola página de código. Un AXE2 trae de 1 a 16 páginas (64 KiB)
de imagen, con el texto de solo lectura y los datos escribibles. La cabecera
mide 32 bytes, little-endian, y la imagen va justo después:

| Offset | Bytes | Contenido |
|---|---|---|
| 0 | 4 | magic `AXE2` (`41 58 45 32`) |
| 4 | 4 | bytes de imagen en el archivo (1 a 65536) |
| 8 | 8 | punto de entrada, dentro del texto |
| 16 | 4 | bytes de texto: el principio de la imagen, redondeado hacia arriba a páginas |
| 20 | 4 | tamaño en memoria (de lo que hay en el archivo hasta 65536): lo que pasa del archivo queda en cero (bss) |
| 24 | 8 | reservado, en cero (EX-02: si no lo está, `exec bad size`) |

Las páginas de texto quedan presentes, de usuario, de solo lectura y
ejecutables (`5`). Las demás de la imagen y la de bss son de lectura y
escritura, sin ejecución. Se carga con `build_image` (`sched.lap`) en el mismo
PML4 por proceso que un AXE1, y `exec`, `exec2` y `zone exec` / `zone pair`
eligen una u otra por el magic.

### Distribución de memoria de usuario

| Región | AXE1 (legado) | AXE2 |
|---|---|---|
| Imagen | `0x400000`, 1 página, solo lectura y ejecutable | `0x400000`, 1 a 16 páginas; texto RX, datos y bss RW sin ejecución |
| Página de E/S | `0x401000`, sola (EX-04; antes compartida con la pila) | `0x410000`, sola |
| Guarda | `0x40E000`, sin mapa (EX-04) | `0x411000`, sin mapa (EX-03) |
| Pila | `0x40F000`..`0x410000`, tope `0x410000` (EX-04) | `0x412000`..`0x413000`, tope `0x413000` |
| Páginas de la syscall 8 | desde `0x402000`, hasta `0x40D000` (12 como máximo) | desde `0x413000` |
| Nombre de las syscalls 6, 7 y 27 | `0x401800` | `0x410800` |
| Datos de las syscalls 6 y 7 | `0x401C00` | `0x410C00` |

Los búferes de E/S dejaron de ser direcciones del kernel: el kernel los busca
en `uio_base()` (`proc_io` del proceso en curso: `0x401000` si es un AXE1, la
página de E/S si es un AXE2), así que los programas que ya existen no
cambian. Los rangos que un programa pasa al kernel (UDP, TCP, trazas) se
validan región por región (`uptr_range_ok`, `udp.lap`): un rango puede
cruzar de una página a la siguiente si están pegadas, pero no un hueco
(entre el fin de la imagen y `0x410000`, ni la guarda `0x411000`), ni escribir
en el texto, ni pasar del tope de la pila o de las páginas pedidas. Un proceso toma hasta 32 páginas
(el máximo de un AXE2 es 16 de imagen + 2 + 4 de tablas).

Un AXE2 válido que no cabe en el cupo de su zona falla con `zone fail 6` sin
dejar páginas tomadas. `grande` (4 páginas de imagen) toma 10 páginas, que son
las que devuelve al salir (`freed=10`): 3 tablas (PML4, PDPT, PD), 1 tabla de
páginas (`0x400000` y `0x410000` comparten una), 4 de imagen, la de E/S y la
pila. La guarda no toma nada: es una entrada de la tabla de páginas en cero.

### Página de guarda de la pila (EX-03)

La pila de un AXE2 crece hacia abajo y antes de EX-03 estaba pegada a la
página de E/S (`0x410000`): un desborde pisaba el nombre y los datos de las
syscalls 6, 7 y 27 y moría recién bajo la E/S, en `0x40fxxx`. Ahora
`0x411000` no tiene mapa: el primer acceso de la pila a esa página es un
`#PF` en anillo 3 (`vec=14`, `err=0x6` al escribir), el kernel mata solo a ese
proceso (`user killed`), devuelve sus páginas y el shell y los demás procesos
siguen. La E/S ya no es contigua a la pila para el kernel: `uptr_range_ok`
niega con `-14` un rango que cruce de la E/S a la guarda o de la guarda a la
pila.

Cubre la pila que baja en pasos de menos de una página (recursión, `push`,
`call`), y el `rsp` puesto a mano en la guarda o bajo la E/S (el hueco sin mapa
hasta el fin de la imagen).

**Marco local de más de 4096 bytes (EX-06, cerrado por Copihue v0.44.2).** Hasta
v0.44.1 el compilador bajaba `rsp` de una vez (`sub rsp, 8192`) y las escrituras
del cuerpo caían en `0x410xxx`, en la E/S, sin pasar por la guarda. Desde
v0.44.2 el prólogo de una función con marco N ≥ 4096 sondea la pila: tras
`push rbp` / `mov rbp, rsp` hace `mov r11, N` y, en bucle, `sub rsp, 4096` +
`or qword [rsp], 0` + `sub r11, 4096` + `cmp` / `ja`; al final `sub rsp, r11` +
`or qword [rsp], 0`. Con la pila en `0x412000..0x413000`, el segundo sondeo
(`rsp` ya bajo `0x412000`) toca `0x411xxx`, la guarda, y es un `#PF` de
escritura antes de que corra una sola línea del cuerpo (`atk2` modo `y`:
`vec=14 err=0x4 addr=0x411xxx`, el error que informó QEMU con el `or` sobre una
página sin mapa; la prueba lo fija así). La prueba ya lo exige. Los marcos de
menos de 4096 bytes no cambian. Como el sondeo toca cada página del camino, la
guarda no se puede saltar con ningún tamaño de marco compilado con v0.44.2.
En un AXE1 también (EX-07): `zatk` modo `y` cae en `0x40Exxx`, ver más abajo.

### Página de guarda de la pila de un AXE1 (EX-04)

Un AXE1 tenía la pila y la E/S en la misma página (`0x401000`): un desborde
bajaba desde `0x402000`, pisaba los datos (`0x401C00`) y el nombre (`0x401800`) de
las syscalls 6, 7 y 27 y moría recién bajo la página, en el código de solo
lectura. Ahora la E/S sigue sola en `0x401000` y las páginas de la syscall 8
siguen desde `0x402000` (los programas que existen y los 16 ataques de
`zatk` no cambian: las direcciones que usan son las mismas). Lo que se mueve
es la pila: `0x40F000`..`0x410000`, con `0x40E000` sin mapa debajo. `build_proc`
la arma cuando `exec_build` pone `build_guard`; desde EX-05 también las demos del kernel (`hh`, `nx` y
`sched` con `build_proc_g`, y `user` a mano), que antes seguían con la distribución vieja; `proc_stk[pi]` guarda su base. MEM-SEC-01: `build_guard` ya no existe, `legacy_fill` arma la guarda siempre y `proc_guard[pi]` guarda su dirección (`0x40E000` en un AXE1, `0x411000` en un AXE2) para clasificar el `#PF` y negar que se mapee (ver [memsec.md](memsec.md)).

- El primer acceso de la pila a la guarda es un `#PF` en anillo 3 (`err=0x6`
  al escribir): el kernel mata solo a ese proceso y devuelve sus páginas.
- Las páginas de la syscall 8 de un AXE1 llegan hasta `0x40D000` (12 como
  máximo; `zone_sys_alloc` da `-3` si no); una página pedida nunca queda
  pegada a la pila ni sobre la guarda.
- `uptr_range_ok` trata la pila como región propia: un rango no cruza de lo
  pedido a la guarda ni de la guarda a la pila.
- Cuesta una página más por AXE1 (7 en vez de 6: 3 tablas, 1 tabla de páginas,
  código, E/S y pila), que es lo que devuelve `exit` (`freed=7`).
- Un marco local de más de 4096 bytes: desde Copihue v0.44.2 el prólogo sondea
  la pila (ver arriba, EX-06). Hasta v0.44.1 saltaba la guarda. EX-07 lo prueba
  en un AXE1: `zatk` modo `y` (`let b: [u8; 8192]`) hace `vec=14 err=0x4
  addr=0x40Exxx` (el sondeo con `rsp` ya bajo `0x40F000` toca la
  guarda) antes de que corra el cuerpo, y muere solo ese proceso. No hizo
  falta cambiar el kernel ni el diseño: AXE1 tenía guarda y el compilador
  pinneado emite el sondeo en un `--flat` sin `--axe2`.

`zatk` gana cuatro modos (`s`, `t`, `v`, y desde EX-07 `y`; ver `docs/zonas.md`) y
`tests/qemu_atk1_test.sh` corre los 16 de siempre más esos cuatro, y `exec2 zatk
hola` / `exec2 hola zatk` con la recursión sin fin: muere solo `zatk` en
`0x40Exxx`, `hola` dice `desde disco` y devuelve sus 7 páginas, y el shell sigue.

| Línea | Causa |
|---|---|
| `exec bad size` | cabecera de menos de 32 bytes, tamaño 0 o mayor que 65536 o que el archivo, tamaño en memoria menor que el del archivo o mayor que 65536, o texto 0 o mayor que el tamaño |
| `exec bad entry` | la entrada no cae en `0x400000` .. `0x400000+texto` |

### Salida por líneas

La syscall 1 escribe un carácter. Con dos procesos y el PIT repartiendo la
CPU, sus líneas se mezclaban a mitad de palabra. Desde EX-01 los procesos
que carga `exec` (y `exec2`, `zone exec`, `zone pair`) juntan sus caracteres
y los sacan de una vez al llegar un `\n` (o a los 128 bytes), con
interrupciones apagadas, y el resto se vacía antes de cualquier mensaje del
kernel sobre ese proceso (salida, falla, muerte). Las demos de `sched`, `nx`
y `hh` siguen con salida carácter a carácter: la prueba de `sched` usa la
mezcla de sus letras como evidencia de que el PIT los alterna.

SHELL-PREEMPT: el `\n` que vacía la línea toma la línea de la consola
(`LK_CON`, docs/zonas.md «Candados y shell apropiable»); si el shell está a
mitad de una línea suya, la syscall espera y se vuelve a ejecutar entera (los
caracteres que solo van al búfer no esperan). Una línea de más de 128 bytes
sale en dos vaciados; si entre los dos no salió nada más, el segundo sigue la
misma línea (antes, en segundo plano, `bg_nl` la partía).

### `grande`, el programa de prueba

`src/user/grande.lap` (`copihue --flat 0x400000`, 1965 bytes de código) es el
código de un AXE2 de 3 páginas más una de bss. `exec bigplant` lo arma: la
página 1 es el código; las páginas 2 y 3 llevan un patrón que el programa
conoce (`big_pat` en `exec.lap`, `pat` en el programa); la 4 es bss.
`exec bigplant` escribe en la raíz:

| Nombre | Qué es |
|---|---|
| `grande` | AXE2 válido; `big ok` si lee el patrón, la bss en cero, escribe y lee de vuelta las 3 páginas de datos, y deja y recupera el archivo `gdat` con las syscalls 6 y 7 (nombre y datos en `0x410800` y `0x410C00`) |
| `grandew` | el mismo con 2 páginas de texto: su escritura en la segunda cae en solo lectura y el kernel lo mata (`user killed pid=1 vec=14 err=0x7`) |
| `gbad1` | tamaño en memoria de 65537 |
| `gbad2` | texto 0 |
| `gbad3` | entrada en la página de datos |
| `gbad4` | archivo más corto que el tamaño de la cabecera |

`tests/qemu_big_test.sh` (`make qemu-big-test`, y parte de `make qemu-test`)
corre todo eso, `exec2 grande hola` (un AXE2 y un AXE1 a la vez) y
`zone exec` de `grande` en una zona de 16 páginas (sin fugas) y en una de 8
(`zone fail 6`).

## Empacar un AXE2 con mkaxe.sh (EX-02)

```
scripts/mkaxe.sh [-d datos.bin] [-b bss] payload.bin salida.axe salida.lap [funcion]
```

Sin opciones y con un payload de 1 a 4080 bytes sale un AXE1, como siempre.
Sale un AXE2 si el payload pasa de 4080 bytes o si se pide `-d` o `-b`:

| Parte | Dónde queda |
|---|---|
| `payload.bin` (texto) | principio de la imagen; el campo `text` de la cabecera es su largo; se rellena con ceros hasta la página |
| `-d datos.bin` | en la primera página después del texto; cuenta como imagen en el archivo |
| `-b bss` | bytes en cero detrás de los datos, o en la página siguiente al texto si no hay datos (la bss no puede compartir página con el texto, que es de solo lectura); no ocupa archivo |

El campo `mem` es todo eso sumado y la imagen no puede pasar de 64 KiB (16
páginas); `mkaxe.sh` rechaza lo que se pase, un payload vacío, datos vacíos o
inexistentes y una bss que no es un número. El `.lap` que genera limpia el
buffer que le pasan y solo escribe las palabras no nulas: una página de datos
casi vacía cuesta poco kernel, una llena unos 5 bytes por byte.

**Desde EX-05 lo arma el compilador** (Copihue v0.44.1): `copihue --flat
0x400000 --axe2 --sizes -o pag2.axe src/user/pag2.lap` escribe el AXE2 entero,
cabecera de 32 bytes incluida, y `--sizes` imprime `text`, `data`, `bss`,
`text_bytes`, `image`, `memsize` y `entry` por la salida estándar. Los `let` con
valor son los datos (empiezan en la página siguiente al texto), los `let` sin
valor son la bss (pegada a los datos, sin bytes en el archivo) y `align(4096)
fn` pone una función en la segunda página de texto. `entry` es la dirección
virtual absoluta de `_start` (`0x400000`) y `text_bytes` el texto redondeado a
páginas. Después `scripts/chksizes.sh` compara `--sizes` con lo esperado
(`pag2`: `data=12 bss=4084 text_bytes=8192 image=8204 memsize=12288`; `atk2`:
`data=20 bss=8172 text_bytes=4096 image=4116 memsize=12288`) y `mkaxe.sh -a
pag2.axe pag2_img.lap pag2_fill` valida la cabecera (magic, imagen = archivo - 32,
texto, memoria, reservado en cero, entrada dentro del texto), no toca el AXE2 y
deja el `.lap` que lo embebe. El camino de antes (`mkaxe.sh -d datos -b bss
payload.bin`, con las páginas armadas a mano) sigue para un compilador sin
`--axe2`.

`exec axe2plant` escribe en la raíz:

| Nombre | Qué es |
|---|---|
| `pag2` | 2 páginas de texto (`where`, con `align(4096)`, está en `0x401000`) + 1 de datos y bss (`SEG2` en el byte 0, `DE AD BE EF` en el 4, `Z` en el 8, bss del 12 al final). `exec pag2` imprime `pag2 ok`; toma 9 páginas |
| `atk2` | texto de `src/user/atk2.lap`, datos de 20 bytes en `0x401000` con un `ret` (`0xC3`) en el byte 0 y `ATK2` en el 16, y la bss hasta `0x403000` |
| `atk2w` | `atk2` con 2 páginas de texto (el kernel estira la imagen a 8192 bytes con ceros y pone `text` en 8192): la segunda, que en `atk2` es de datos, es de solo lectura |

`exec hdrcheck` arma `pag2` en memoria, le estropea la cabecera de a una (29
casos) y pasa cada una por `exec_hdr`, la función que usan `exec`, `exec2` y
`zone exec`. Imprime `hdr <caso> ok|bad size|bad entry|bad magic`; lo esperado
está en `tests/qemu_axe2_test.sh`. Rechaza: tamaño de imagen 0, 65537, `0xFFFFFFFF`
o más largo que el archivo; memoria menor que la imagen, 0, 17 páginas o
`0xFFFFFFFF`; texto 0, más largo que la imagen o `0xFFFFFFFF`; reservado
distinto de cero; archivo de 15, 31 o 32 bytes o con un byte de menos; entrada
bajo la imagen, justo al final del texto, en datos, en la página de E/S, en el
kernel, en la mitad alta o con el bit 63; magic `AXE3`.

### Ataques de anillo 3 contra un AXE2

`atk2` (en una zona; el modo está en el archivo `q`) hace un ataque por corrida:

| Modo | Ataque | Falla esperada (`user killed`) |
|---|---|---|
| `a` `b` | escribir el primer y el último byte del texto | `vec=14 err=0x7` en `0x400000`, `0x400fff` |
| `c` `d` `e` `f` `q` | ejecutar datos, bss, página de E/S, pila, página de la syscall 8 (con un `ret` de destino) | `vec=14 err=0x15` en `0x401000`, `0x402000`, `0x410000`, `0x412000`, `0x413000` |
| `g` `h` | leer, escribir justo después de la bss | `err=0x4`, `err=0x6` en `0x403000` |
| `i` `j` `k` | leer el hueco antes de la E/S, sobre la pila, bajo la imagen | `err=0x4` en `0x40ffff`, `0x413000`, `0x3fffff` |
| `s` | desbordar la pila hacia abajo (recursión) | `err=0x6` en `0x411xxx`: cae en la guarda sin tocar la E/S |
| `t` `u` `r` | leer el primer byte de la guarda, escribir el último, ejecutarla | `err=0x4` en `0x411000`, `err=0x6` en `0x411fff`, `err=0x14` en `0x411000` |
| `v` `x` | `rsp` dentro de la guarda y un `push`; `rsp` bajo la E/S y un `push` | `err=0x6` en `0x4117f8` y en `0x40f7f8` |
| `y` | marco local de 8 KiB | el sondeo de pila de v0.44.2 cae en la guarda (`0x411xxx`) |
| `l` `m` `n` | leer el kernel, escribir la mitad alta, leer `0x1000` | `err=0x5`, `0x7`, `0x5` |
| `o` | dirección no canónica | `#GP` o `#PF`, según el QEMU |
| `w` en `atk2w` | escribir la segunda página (texto) | `err=0x7` en `0x401000` |
| `w` en `atk2` | escribir la segunda página (datos) | nada: `atk2 w ok` (control) |
| `p` | 16 punteros malos en la syscall 23 op 5 (texto, hueco, guarda, E/S a guarda, fin de imagen, tope de pila, kernel, enormes) | nadie muere: `-14` y el texto igual; 5 rangos válidos (datos a bss, dentro de la E/S y de la pila) funcionan. Corre en la zona global: desde DTRACE-01 una zona recibe `-70` en la 23 antes de que se mire el puntero (`zone trace` ya no existe) |

Todos los que matan dejan `zone ls` con `pag=0` y sin procesos.

## De dónde sale el archivo

`src/user/hola.lap` es el programa (`copihue --flat 0x400000`).
`scripts/mkaxe.sh` (sh, `od` y `awk`; sin Python) le pone la cabecera
y genera `exec_img.lap`, un `exec_fill` con esos bytes.

No armamos `data.img` en el host. El superbloque, el CRC y el
directorio ya están en el kernel, y `make qemu-test` parte de un disco
en cero: otra copia del formato se desfasaría. `exec plant` escribe
con `fs_write` tres archivos:

| Nombre | Qué es |
|---|---|
| `hola` | imagen válida; imprime `desde disco` |
| `malo` | el mismo archivo con el primer byte del magic en cero (el CRC del bloque sí calza) |
| `gordo` | magic bueno y tamaño 65535 |

`exec hola` no salta a la copia embebida: vuelve a leer el archivo con
`fs_read`. Si se pisó un byte del bloque (`fs corrupt hola`), la
lectura falla por checksum y no hay proceso.

`exec plant` escribe `hola`, `malo` y `gordo` en la raíz, después de `fs blocks`
(el directorio de la raíz guarda hasta 64 entradas; ver fs.md).

## AXE1 y `const` / `align(4096) let` desde el compilador (EX-08)

Con Copihue v0.44.3 o posterior (el pin es v0.45.29), `copihue --flat 0x400000 --axe1 [--sizes] -o p.axe p.lap`
escribe el AXE1 entero: 16 bytes de cabecera (magic, tamaño de la imagen u32,
entrada u64 = dirección de `_start`) y la imagen, de 1 a 4080 bytes. `zatk`
(`src/user/ataque.lap`) se arma así (`make`: `--sizes` se compara con
`scripts/chksizes.sh` y `mkaxe.sh -a` valida la cabecera y deja el `.lap`);
el archivo es idéntico byte por byte al que armaba `mkaxe.sh` a mano y los
ataques de AXE1 pasan igual. Los otros AXE1 siguen por `mkaxe.sh`. La cabecera
AXE1 no separa texto y datos: un AXE1 del compilador no debería tener `let`
globales (ver `docs/PEDIDOS_COPIHUE.md`, EX-08).

`src/user/cal.lap` (`exec axe2plant` lo escribe como `cal`; `exec cal`) es un
AXE2 de 3 páginas con `const N = 8;` como largo de `[u8; N]` (globales y local)
y dos `align(4096) let`: `tab` (con valor) en `0x401000` y `zbuf` (bss) en
`0x402000`. `--sizes` dice `data_at=0x401000` y `bss_at=0x402000`, y el programa
las lee por nombre y por dirección. Imprime `cal ok` y devuelve 9 páginas.

`src/user/chk.lap` (EX-15; `exec axe2plant` lo escribe como `chk`; `exec chk`)
es el programa de prueba de `--checked` (también se compila así `httpd`, que
lee peticiones de la red; ver `docs/red.md`) (`--flat 0x400000
--axe2 --checked`). Con Copihue v0.45.9 el trap de límites de un `--flat` es un
`ud2`: `chk` imprime `chk go`, escribe en un arreglo local de 4 con el índice 7
(de un global) y muere con `exception: vector 6 #UD invalid opcode rip=...` y
`user killed pid=1 vec=6 ... addr=...`, con el RIP en ese `ud2`. Si la
escritura pasara, imprimiría `chk survived`.

## Procesos: fork, exec y wait (etapa 4)

Código en `src/kernel/copihue/fork.lap` (más `sched.lap`: `proc_tables`,
`image_fill`, `legacy_fill`, `exit_current(code)`; y `exec.lap`: `exec_take`).
Syscalls nuevas; las viejas no cambian de número:

| Syscall | Qué hace | Resultado |
|---|---|---|
| 5 `exit(code)` | como antes; además guarda `code & 255` | no vuelve |
| 29 `fork()` | hijo que **comparte** cada página de usuario del padre con copia en escritura (COW-01) | hijo: 0; padre: pid del hijo; o `FORK_E_*` |
| 30 `exec(nombre)` | reemplaza la imagen por un AXE1/AXE2 del disco | no vuelve; o `EXEC_E_*` |
| 31 `wait(pid, flags)` | recoge un hijo zombi; `pid` -1 es cualquiera; `flags & 1` no bloquea | dos valores: `rax` = pid del hijo y `rdx` = su código; o `rax` = `WAIT_E_*` y `rdx` = `WAIT_NOCODE` (-1) |
| 35 `mem_stat(sel, va)` | métricas de memoria para las pruebas (COW-01): marcos libres, compartidos, contadores COW y referencias del marco de `va`; solo la zona global | el valor (>= 0); o `MSTAT_E_*` (-80..-83) |

**Dos valores (PIN24, Copihue v0.45.24).** `sys_user` (`usermode.lap`) es
`syscall fn ... -> (i64, i64)`: el resultado va en `rax` y un segundo valor en
`rdx`. En anillo 3 se leen con `let (pid, code) = syscall2(31, pid, flags);`.
Solo wait tiene segundo valor:

| `rax` | `rdx` |
|---|---|
| pid del hijo (> 0) | su código: `exit` guarda 0..255; muerto por una excepción, `256 + vector` |
| `WAIT_E_*` (-60..-65), `SYS_E_CTX` (-39), o -1 si la zona niega la 31 | `WAIT_NOCODE` = -1, siempre |

El código solo vale si `rax > 0`. `WAIT_NOCODE` es negativo y un código de
verdad nunca lo es, así que -1 en `rdx` no se confunde con un `exit(0)` ni con
el código de un wait anterior. Las demás syscalls dan en `rax` lo mismo que
antes y 0 en `rdx` (antes `rdx` traía lo que dejara el cuerpo de la syscall:
un valor del kernel). El marco de vuelta no cambia: el compilador pone `rdx`
antes del `leave`, y `r11`, `rcx`, la pila de usuario y `sysret` siguen igual.
Un proceso que vuelve por `resume_frame` (yield, el hijo de fork, un wait que
durmió) tiene los registros del marco armado por `forge` (en 0); un wait que
durmió vuelve a ejecutar el `syscall` y sale por `sys_user` con sus dos valores.

**Registros al volver (PIN25, Copihue v0.45.25).** Después de `sysret`, anillo
3 recibe en `rax` (y en `rdx`) lo que devolvió `sys_user`, y en `rbx`, `rsi`,
`rdi`, `r8`, `r9` y `r10` cero: el epílogo de la `syscall fn` los pone en cero
(hallazgo 104 de Copihue). `rcx`, `r11` y `rsp` son los del propio programa, y
`rbp` y `r12`–`r15` vuelven como los dejó. `rdx` es el segundo valor devuelto:
0 salvo en wait. Con v0.45.24 esos registros traían lo que el cuerpo dejó: el
argumento del usuario que el prólogo movió, o datos del kernel (en wait(99),
`rdi` = `0x6ff20`, una dirección de la pila de syscall). `regs`
(`src/user/regs.lap`) lo comprueba en `tests/qemu_fork_test.sh`. Esto vale
para la vuelta por `sysret`; un proceso que vuelve por `resume_frame` recibe
los registros del marco que armó `forge` (arriba).

**`ptr` se quitó (PIN24).** Hasta la etapa 4 era `wait(pid, ptr, flags)` y el
kernel escribía el código en `*ptr` después de validarlo (`user_w8_ok`). Con
`rdx` nadie lo necesita: los únicos que llamaban a la 31 eran `fork` y `fwait`
(`src/user/`), que ahora usan `syscall2`. Ahora `flags` es el segundo argumento
(`rsi`), el kernel no escribe en memoria del proceso para wait, y se fueron
`user_w8_ok` y `WAIT_E_FAULT`. El -64 queda sin usar para que no signifique
otra cosa. Un programa armado con la ABI vieja (`wait(pid, ptr, flags)`) pasa
`ptr` como `flags`: con un puntero alineado, `flags & 1` es 0 y wait bloquea;
no hay ninguno en el árbol.

Cada resultado tiene su propio código y nombre (`const` en `fork.lap`). Ninguno
se pisa con `-1` (la máscara de una zona lo niega), `-2` (escape) ni los de
`zone.lap`:

| Código | Nombre | Cuándo |
|---|---|---|
| -39 | `SYS_E_CTX` | 29/30/31 fuera del planificador (la demo `user`) |
| -40 | `FORK_E_NOMEM` | el PMM no tiene marcos |
| -41 | `FORK_E_NOSLOT` | la tabla de procesos está llena: las 8 ranuras ocupadas (vivos o zombis sin recoger; con 2 ranuras era «la otra ranura está ocupada») |
| -42 | `FORK_E_QUOTA` | la zona llegó a su tope de páginas |
| -43 | `FORK_E_NPROC` | la zona llegó a su tope de procesos |
| -44 | `FORK_E_MAP` | el mapa del hijo falló por otra cosa (no debería pasar) |
| -45 | `FORK_E_SOCK` | RED-05: un socket del padre ya tiene `SOCK_REFMAX` (6) referencias y el hijo no puede heredarlo; fork deshace las que ya había sumado |
| -50 | `EXEC_E_NOENT` | el archivo no está |
| -51 | `EXEC_E_FORMAT` | cabecera inválida (magic, entrada, tamaños que no cierran) |
| -52 | `EXEC_E_TOOBIG` | la cabecera pide más de lo que cabe (AXE1 > 4080 B; AXE2 > 64 KiB) |
| -53 | `EXEC_E_CORRUPT` | CRC de un bloque |
| -54 | `EXEC_E_NOMEM` | sin marcos para la imagen nueva |
| -55 | `EXEC_E_FAULT` | el nombre no es memoria legible del proceso |
| -56 | `EXEC_E_IO` | otro error del sistema de archivos |
| -57 | `EXEC_E_QUOTA` | la zona llegó a su tope de páginas |
| -58 | `EXEC_E_NAME` | nombre vacío o sin 0 en 16 bytes |
| -60 | `WAIT_E_NOCHILD` | no hay hijos |
| -61 | `WAIT_E_ALIVE` | el hijo vive, con `flags & 1` (SCHED: sin `flags & 1` wait duerme aunque no haya otro proceso listo) |
| -62 | `WAIT_E_NOENT` | ningún proceso, vivo o zombi, tiene ese pid |
| -63 | `WAIT_E_NOTCHILD` | el pid existe pero no es hijo |
| -64 | (sin usar) | era `WAIT_E_FAULT`, el `ptr` de wait; se quitó en PIN24 |
| -65 | `WAIT_E_ARG` | pid 0 o menor que -1 |
| -80 | `MSTAT_E_DENIED` | 33 desde una zona que no es la global (antes de la máscara; `zone-deny` b 6) |
| -81 | `MSTAT_E_SEL` | 33 con un selector que no existe |
| -82 | `MSTAT_E_NOTMAPPED` | 33 sel 4: `va` no es una página de usuario presente del proceso |
| -83 | `MSTAT_E_NOFRAME` | 33 sel 4: la hoja está pero su marco no es uno en uso del PMM (no debería pasar) |

**Espacio de direcciones.** Ya existía desde la etapa de `sched`: cada proceso
tiene su PML4; PML4[256..511] apuntan a una PDPT compartida sin bit de usuario
(`shared_init`, `attach_half`); `switch_to` y la salida cambian CR3. Todas las
tablas de un proceso (PML4, PDPT, PD y cada PT que crea `map_in`) quedan
registradas en `proc_pages` con sus páginas, y `release_proc` las devuelve
(`pml4 free` en la demo `sched`). La prueba de fork lo comprueba con el pool del
PMM antes y después (`fork free`). Las dos tablas de la mitad compartida se toman
una sola vez en el primer exec y se quedan.

**Ranuras: `NPROC` = 8 (SCHED).** Hasta SCHED eran 2, con las pilas de anillo
0 y de syscall fijas en la RAM baja (0x60000/0x68000 y 0x70000/0x78000). Ahora
cada ranura tiene 64 KiB en `kstk_area` (`fork.lap`, en la `.bss` de la imagen,
la mitad alta que comparten todas las tablas): la pila de TSS.rsp0 y la de
syscall, 32 KiB cada una con su página más baja como guarda sin hoja
(`kguard_proc_va`, `nx_split`; `vm kguard` las comprueba). Todas las tablas por
ranura son `[i64; NPROC]`. El mapa está en `docs/zonas.md`, «Ranuras y pilas».
fork toma la primera ranura libre; con las 8 ocupadas (vivos o zombis sin
recoger) da `FORK_E_NOSLOT` (-41): la tabla de procesos está llena. Es el mismo
hecho que con 2 ranuras se decía «la otra ranura está ocupada»; no es el tope
de procesos de la zona (`FORK_E_NPROC`, -43, que en una zona con manifiesto es
la clave `procs=`, 2 si falta).

**fork.** `sys_fork` toma la primera ranura libre, un pid nuevo (9, 10, ...;
1..8 son los de las ranuras que arma el shell, pid = ranura + 1; antes de SCHED
fork empezaba en 3), la zona del padre (cuenta en su tope de
procesos), tablas nuevas, y recorre la mitad baja del padre (`fork_space`): cada
hoja con bit de usuario se **comparte** con el hijo (`fork_page`, COW-01, abajo):
el mismo marco, con una referencia más, en la lista `proc_pages` del hijo junto
con sus tablas. Hasta COW-01 cada hoja iba a un marco nuevo copiado por
`fork_buf`. El hijo arranca en la instrucción que sigue al
`syscall`, con la misma pila y `rbp`, `rax` = 0 y los demás registros en 0 (lo
mismo que un `yield`). Desde RED-05 hereda los sockets UDP y TCP del padre (mismo fd, mismo socket, una referencia más; ver `docs/red.md`, «Sockets heredados en fork (RED-05)»). Si algo falla, `release_proc` del hijo
devuelve lo que se tomó y el padre recibe el código.

### Copia en escritura (COW-01)

**Referencias por marco** (`pmm.lap`). `pmm_ref` (`[u8; 32768]`, en la
`.bss`, sin asignación) lleva cuántos espacios usan cada marco: `alloc_from`
lo deja en 1, `pmm_ref_inc` suma una y `pmm_unref(pa, &left)` resta una y
devuelve el marco al pool solo cuando llega a 0 (`left` = las que quedan). El
tope es `PMM_REF_MAX` = 255 (con 8 ranuras un marco tiene a lo más 8): el
siguiente `pmm_ref_inc` da `PMM_E_REFMAX` y el contador no da la vuelta.
`free_page` de un marco con 2 o más referencias da `PMM_E_SHARED` y no lo
toca; un `pmm_unref` de un marco ya libre es `PMM_E_DOUBLE` (`left` = -1, no
un contador negativo). `pmm_zone` (`[u8; 32768]`) guarda la zona a la que se
cobró el marco al entregarlo; al volver al pool se descuenta de esa zona, no
de la que esté en `charge_zone` en ese momento. `pmm_nshared` cuenta los
marcos con 2 o más referencias. `pmm edge` prueba cada borde (`ref-inc`,
`ref-free -> shared`, `ref-max -> refmax`, `ref-again -> double`, ...).

| Código | Nombre | Cuándo |
|---|---|---|
| 7 | `PMM_E_SHARED` | `free_page` de un marco que otro espacio todavía usa |
| 8 | `PMM_E_REFMAX` | `pmm_ref_inc` con el contador en `PMM_REF_MAX` |

**fork** (`fork_page`, `fork.lap`). Por cada hoja de usuario del padre:
`pmm_ref_inc` del marco, `track` en la lista del hijo y la hoja del hijo con
los permisos del padre. Si la hoja es escribible (o ya era COW de un fork
anterior: fork anidado), la del hijo y la del padre quedan con RW = 0 y el
bit `PTE_COW` (bit 9, `0x200`, uno de los que la CPU deja al sistema;
`paging.lap`). La del padre cambia con `protect_in`, que hace `invlpg`, y al
terminar fork recarga CR3: el padre tampoco escribe por una TLB vieja. Una
hoja de solo lectura (el texto) se comparte tal cual; escribirla sigue siendo
un fallo de verdad. El orden (referencia, `track`, hoja del hijo, hoja del
padre) deja todo deshacible: si fork falla, `release_proc` del hijo suelta
sus referencias y una hoja COW del padre con 1 referencia pasa a escribible en
la siguiente escritura, sin copiar.

**#PF** (`cow_fault`, `vm.lap`, llamado primero en `exc14`, `idt.lap`). Un
fallo presente y de escritura (código de error P = 1, W/R = 1) en la mitad
baja, sobre una hoja de usuario con `PTE_COW` del proceso en curso:

| Referencias | Qué pasa |
|---|---|
| 1 | la hoja pasa a RW = 1 sin `PTE_COW`, `invlpg`, y se reintenta. Sin marco nuevo ni cuota (`reuse`) |
| > 1 | marco nuevo (`alloc_high_page`) cobrado a la zona del proceso. Copia de 4 KiB por `cow_buf` (leída por la va todavía de solo lectura, escrita por la va con el marco nuevo), la hoja apunta al marco nuevo con RW = 1 sin `PTE_COW`, `invlpg`, `proc_pages` cambia el viejo por el nuevo y el viejo suelta una referencia (`copies`) |
| > 1, zona en su cuota o sin marcos | `cow deny pid=<p> va=<página> why=quota` (o `why=nomem`) y `user_kill`: el proceso muere con `256 + 14` como cualquier #PF de anillo 3, sin tocar el marco compartido ni al otro proceso (`denied`) |

Cualquier otro #PF sigue como antes. U/S puede ser 0: una syscall que escribe
en el búfer del proceso (`trace_ctl` op 5, la lectura de zona en la página de
E/S, `recv`) toca una página COW con CR0.WP prendido; el caso es el mismo, y si
no hay cuota muere el proceso que hizo la syscall. `user_page_ok(va, 1)` toma
una hoja COW como escribible. Dos razones más de `cow deny`, que no deberían
pasar: `badframe` (la hoja apunta a un marco que el PMM no tiene en uso) y
`untracked` (el marco no está en la lista del proceso).

**Cuota de la zona.** `zone_pages` cuenta marcos físicos, no hojas. fork no
cobra las páginas compartidas: cobra solo las tablas del hijo (PML4, PDPT, PD y
la PT de `0x400000`: 4 marcos para un AXE2). Cada copia COW es un marco nuevo y
se cobra a la zona del proceso que escribe: ahí se hace cumplir el tope. Un
marco compartido queda cobrado a la zona que lo pagó (`pmm_zone`) hasta que lo
suelta el último; entonces vuelve a esa zona (sin `zone_pages` negativo: la
cuenta baja una vez por marco). Al salir el padre y todos los hijos la zona
queda en `pag=0` y el pool como antes.

**Salida y exec.** `release_proc` y la imagen vieja de `exec` hacen
`pmm_unref` de cada página de la lista: un marco compartido se queda con el
otro proceso y vuelve al pool con el último. `exit pid=<p> freed=<n>` cuenta
las páginas que el proceso soltó (las que todavía compartía también).

**Sondas** (`trace.lap`). `pf` ve todo #PF, también los COW (antes de
resolverlos). `pg-alloc` ve el marco de cada copia. `pg-free` solo un marco que
vuelve al pool: un `pmm_unref` que deja referencias no es `pg-free`.

**Métricas.** `fork cow` en el shell: `fork cow free=<marcos libres>
shared=<marcos con 2+ referencias> forked=<páginas compartidas por fork>
copies=<copias> reuse=<sin copia> denied=<negados>`. Las mismas por la
syscall 35 `mem_stat(sel, va)` (solo la zona global): 0 libres, 1 compartidos,
2 copias, 3 sin copia, 4 referencias del marco de `va`, 5 negados, 6
compartidas por fork.

**Prueba.** `tests/qemu_cow_test.sh` (`make qemu-cow-test`, también en `make
qemu-test`), con `cow` y `cowq` (`src/user/`, AXE2, los escribe `fork plant`):
(a) tras fork el marco de `val` tiene 2 referencias y fork gastó solo las 4
tablas del hijo (más las copias COW que ya hubo, la pila); una escritura del
kernel en `kbuf` y una de anillo 3 en `val` copian una página cada una; (b) la
escritura del hijo no llega al padre y la del padre no llega al hijo (el hijo
espera, cediendo la CPU, a que su marco baje a 1 referencia); (c) en una zona
de 20 páginas el hijo llena la cuota con la syscall 8 y su escritura COW da
`cow deny ... why=quota`: muere con 270, el padre sigue con `val` = 33 y
escribe sin copiar, la zona queda en `pag=0`; (d) con todos fuera, 0 marcos
fugados y 0 compartidos (`fork free`, `fork cow` y la propia syscall 33); (e)
tres hijos escriben la misma página compartida y el primero con un nieto.

**exit, zombis y wait.** `exit_current(code)` guarda el código. Si el padre
sigue vivo, el hijo devuelve todas sus páginas igual, pero su ranura queda zombi
(estado 5) con su pid y su código hasta que el padre lo recoja; si el padre
estaba en `wait` (estado 6), se despierta. Sin padre la ranura queda libre. Un
proceso muerto por una excepción guarda `256 + vector`, que no se confunde con
un `exit` (8 bits). Si el padre sale antes, sus hijos quedan huérfanos y un
zombi suyo se libera (`orphan_children`). `wait` bloqueante deja al padre en el
estado 6 y le arma un marco que vuelve a ejecutar el `syscall` (como `recv` de
UDP), con los demás GPR en 0 salvo `rbp`. **wait bloqueante (SCHED):** duerme
aunque no haya otro proceso que pueda correr (el hijo duerme en `recv`): la CPU
va al próximo proceso listo; si no hay, con zonas en segundo plano vuelve al
shell (que sigue atendiendo), y si no, a la tarea ociosa (`idle_loop`, `hlt` en
su propia pila; `timer_idle_switch` reanuda al primero que quede listo). Sin
espera activa. Antes devolvía `WAIT_E_ALIVE` en ese caso; ahora -61 sale solo
con `flags & 1`. Si al hijo lo retiran sin exit (halt, kill, `cputot`),
`release_proc` también despierta al padre, y su wait da -62 o -60. El pid va en `rax` y el código en
`rdx` (`sys_wait` devuelve un `WaitRes { pid, code }` y `sys_user` hace
`return (w.pid, w.code)`); en todo error el código es `WAIT_NOCODE`.

**exec.** El nombre se lee byte a byte, validando cada dirección; en una zona se
resuelve en su raíz. La imagen nueva se arma en tablas nuevas mientras la vieja
sigue entera; si falla, se devuelven las páginas nuevas y el proceso sigue con
la suya. Si sale bien: CR3 nuevo, las páginas de la imagen vieja (y sus tablas,
su pila, su E/S y las de la syscall 8) sueltan su referencia (COW-01: un marco que el padre o un hijo todavía comparte se queda con él; si no, vuelve al PMM), mismo pid, misma zona,
pila nueva en cero, y el proceso arranca en la entrada del archivo. El kernel
imprime `uexec pid=N old=K freed=K`. RED-05: los fd de sockets no cambian con exec (no hay `close-on-exec`): siguen abiertos con la imagen nueva y se sueltan con close o al terminar; la prueba lo hace con `rciclo`, que hace exec de `fhijo` con dos sockets abiertos. Mientras se arma, la imagen vieja y la nueva
cuentan a la vez en la cuota de la zona.

**Qué no hay.** Más de 8 ranuras. Compartir páginas entre procesos que no vienen de un mismo fork (memoria compartida explícita). `dup`, `close-on-exec` y
pasar un socket entre procesos que no vienen de un mismo fork (la herencia en fork está desde RED-05). Prioridades (la ronda es pareja).

**SCHED.** `tests/qemu_sched_test.sh` (ver `docs/zonas.md`, «Prueba de
SCHED») prueba la tabla llena con `ptab` (`src/user/ptab.lap`: hijos que salen
y quedan zombis; -41 con 7 hijos, -43 con `procs=3`, y liberar una ranura y
volver a crear) y el wait bloqueante con `wblk` (`src/user/wblk.lap`: el hijo
duerme en `recv` 200 ticks y sale con 42; el padre, sin nadie más listo,
duerme en `wait(-1)` y despierta con `(pid, 42)`; y los bordes -60, -65 con pid
0 y -5, -62, -63 y -61 con `flags & 1`, todos con `rdx=-1`). `fork` llena la
tabla con 6 zombis antes de pedir el fork que da -41 (`fork again err=-41 n=6`)
y los recoge (`fork reaped=6`).

**Pruebas.** `tests/qemu_fork_test.sh` (`make qemu-fork-test`, también en
`make qemu-test`), con `fork plant` (escribe `fork`, `fwait`, `fexec`, `fhijo`, `regs` y, desde SCHED, `gasta`, `ptab` y `wblk`, y desde COW-01 `cow` y `cowq` para `tests/qemu_cow_test.sh`,
de `src/user/`), `fork nomem` (corre `fork` con el pool vacío: `pmm_edge_drain`)
y `fork free` (imprime el pool). Desde PIN24 cada línea de wait imprime los
dos valores de `syscall2`: `fork wait=<pid> rdx=7`, y en `fwait` cada borde
con `rdx=-1` (`fwait nochild=-60 rdx=-1`, ...), el hijo con `rdx=7`, getpid
(una syscall de un valor) con `rdx=0`; `zone exec zf fwait` (zona sin 3, 29
ni 31) da `-1 rdx=-1` en cada wait y `fwait getpid=-1 rdx=0`.
