# Zonas

Aislamiento liviano, al estilo de una jail: un proceso vive en una
zona y no sale de ahí. La zona 0 es la global. Ahí corre el shell.
Solo ella crea zonas y mete un programa en otra.

Hasta 8 zonas, contando la global. Cada una tiene:

| Campo | Qué es |
|---|---|
| id | 0 es la global. Las demás salen de `zone create` |
| nombre | hasta 8 letras o dígitos |
| tope de páginas | cuántos marcos de 4 KiB puede tener |
| máscara | syscalls permitidas. Lo que no está, se niega |
| raíz | el directorio `/zonas/<nombre>`; la zona lo ve como `/` |
| tope de procesos | en una zona nueva son 2 |

## Raíz propia (FS-02)

`zone create nombre paginas` crea `/zonas` (si falta) y `/zonas/<nombre>`
en el sistema de archivos ([fs.md](fs.md)) y deja la ranura viva. La
zona global no tiene raíz propia: ve todo el árbol (`root=/` en `zone ls`).

El programa no elige la raíz ni la zona. Las syscalls 6 y 7 reciben un
nombre relativo (hasta 15 bytes en `0x401800`, con NUL) y el kernel arma
`/zonas/<nombre>/<relativo>`. El relativo puede tener subdirectorios
(`d/n`) si el directorio ya existe: la zona no tiene syscall para crearlos
(`fs mkdir /zonas/a/d` desde el shell). Se niega con **-13**
(`ZONE_E_ESCAPE`; hasta ZONAS-01 era -1, el mismo código que una syscall
fuera de la máscara), suma `niega` y deja `zone-deny` (sonda 19, `b` = 3):

- cualquier `..`, y cualquier `.`;
- una ruta absoluta (empieza con `/`), aunque nombre algo que sí existe
  (`/c`, `/zonas/otra/x`). Dentro de la zona no hay nada que decir con una
  ruta absoluta: se prefirió negarla a reinterpretarla;
- componentes vacíos (`x//y`, `x/`, nombre vacío);
- bytes fuera de 33..126 (espacio, byte alto), o 16 bytes sin NUL.

Un nombre válido que no existe en la raíz de la zona da -7, igual que en
cualquier lugar: un archivo de la zona 0 (`c`) no existe para la zona
aunque esté en `/c`. Los chequeos de largo (`rdi` 0, mayor que 64, -1)
siguen dando -9 antes de leer el nombre y no suman `niega`.

**Compatibilidad.** El mecanismo anterior (un prefijo de nombre,
`zone create nombre prefijo paginas`) se eliminó. La forma de tres
argumentos se rechaza con `zone fail 11`. Los archivos que una zona vieja
dejó en la raíz con su prefijo (`zan`) quedan donde estaban y ya no son
de nadie.

**Rollback.** `fs rollback` vuelve el árbol entero, también `/zonas`. Si el
snapshot es anterior a `zone create`, la zona sigue viva pero su
directorio no existe: escribir da -7 hasta que se vuelva a crear
(`fs mkdir /zonas/<nombre>`).

## Syscalls

La máscara de una zona nueva deja pasar solo estas:

| Número | Qué hace |
|---|---|
| 1 | escribe un carácter |
| 5 | `exit` |
| 6 | escribe un archivo en la raíz de la zona. El nombre está en `0x401800` y los datos en `0x401C00`. `rdi` es el largo. Si la zona tiene cuota de disco y la escritura la haría pasar, -122 (`ZONE_E_DQUOTA`, ver «Cuota de disco») |
| 7 | lee con el mismo convenio. El nombre `@estado` no es un archivo: en una zona da -13 (ver `docs/red.md`, «Servidor HTTP») |
| 8 | pide una página. Si pasa el tope, devuelve -42 (`ZONE_E_QUOTA`, el mismo valor que `FORK_E_QUOTA`; antes de ZONAS-01, -1) y no toma el marco |

Además, solo la zona 0 tiene la **27** `zone_destroy` (ver abajo).
La **35** `mem_stat` (COW-01: marcos libres y compartidos del sistema entero)
es solo de la zona 0: desde otra zona da -80 (`MSTAT_E_DENIED`) antes de mirar
la máscara, suma `niega` y deja `zone-deny` con `b` = 6.

Cualquier otra syscall de una zona distinta de 0 devuelve -1 y suma
`niega`. Cambiar de zona es la syscall 9: desde una zona distinta de
0 devuelve -2 y suma `fuga`, aunque alguien prenda ese bit. No crea
zonas y no toca el tope.

`exec` del shell hereda la zona 0. `zone exec` es el único camino que
pone un proceso en otra zona, y solo lo puede pedir la zona 0. Un
hijo usaría la zona del padre (`zone_for_new`).

## Cuota

El asignador no entrega un marco si la zona ya llegó a su tope. El
error vuelve al que pidió la página. Las otras zonas siguen igual.
Al hacer `exit` esos marcos vuelven al asignador global.

**Cuota y copia en escritura (COW-01).** `pag` cuenta marcos físicos. Tras
`fork` (con `zone fork`) el hijo comparte las páginas del padre: no se cobran
otra vez; fork cobra solo las tablas del hijo (4 marcos para un AXE2). La
primera escritura de una página compartida pide un marco nuevo y lo cobra a la
zona del que escribe: si la zona está en su tope (o no quedan marcos), el
kernel imprime `cow deny pid=<p> va=<página> why=quota` y termina a ese
proceso (código `256 + 14`) sin tocar la página compartida ni al otro proceso.
Si el marco ya tiene una sola referencia (el otro escribió antes o salió), la
escritura no pide marco ni cuota. Cada marco vuelve a la zona que lo pagó
(`pmm_zone`) cuando lo suelta el último que lo usa: al salir todos, `pag=0` y
la memoria libre como antes. Ver `docs/exec.md`, «Copia en escritura».

Si armar el proceso ya no cabe, `zone exec` imprime `zone fail 6` y
suelta lo que alcanzó a tomar. Si el tope de procesos está lleno,
`zone fail 4`.

## Comandos

Solo responden en la zona 0. Si no, `zone denied`.

```
zone create nombre paginas
zone destroy nombre
zone rm nombre ruta
zone ls
zone exec zona programa
zone plant
```

`zone plant` escribe el programa de prueba `ztest` con `fs_write`,
igual que `exec plant`, en la raíz global. El programa de `zone exec` se
lee de la raíz global, no de la de la zona.

`zone ls` muestra `root=/zonas/<nombre>` (`root=/` en la global), `cap`,
`proc`, `pag`, `niega`, `fuga`, `max` y, desde OB-03, `cpu=<cuota>/20` y
`tot=<ticks cobrados>` (los mismos de `zone cpu`).

## Administración de zonas (OB-03)

Todos los comandos son del shell de la zona 0; en una zona dan `zone denied`.
Una zona vive en una ranura de las 8 y su tabla está en RAM: no se guarda en
el disco, así que tras un reinicio hay que volver a crearlas (los archivos de
`/zonas/<nombre>` sí quedan).

| Comando | Qué hace | Salida |
|---|---|---|
| `zone create <nombre> <páginas>` | crea la zona y su raíz `/zonas/<nombre>` (1 a 4096 páginas; nombre de hasta 8 letras o dígitos) | `zone created ...`; `zone fail 11` si el nombre está repetido o mal formado, `zone fail 6` si no hay ranura |
| `zone ls` | una línea por zona viva | `zone <id> <nombre> root= cap= proc= pag= niega= fuga= max= cpu=<cuota>/20 tot=<ticks>` |
| `zone destroy <nombre>` | libera la ranura; los archivos quedan | `zone destroyed N`, `zone busy` |
| `zone rm <nombre> <ruta>` | borra recursivamente dentro de la raíz de la zona | `zone rm ok` |
| `zone cpu <nombre> [n]` | cuota de CPU (n de 0 a 20 ticks por ventana de 20) y contadores | ver «Cuota de CPU» |
| `zone sched <nombre>` | agrega a la máscara las syscalls 4, 25, 26 y 28 (ceder, ver, matar, ticks propios) | `zone sched ok` |
| `zone net <nombre>` | agrega 12..22 (UDP y TCP) | `zone net ok` |
| `zone exec <zona> <programa>` | corre un programa AXE1 del disco (raíz global) dentro de la zona | `zone exec ok` |
| `zone pair <za> <zb> <programa>` | dos copias a la vez, una por zona (`global` vale) | `zone pair ok` |
| `zone plant`, `zone atk`, `zone par`, `zone parcpu` | escriben en el disco los programas de prueba `ztest`, `zatk`, `par` y `parcpu` | `zone ... plant ok` |

Receta para una zona completa, con observabilidad y tope de CPU:

```
zone create web 64        # raíz /zonas/web, 64 páginas
zone sched web            # puede ceder la CPU y ver sus procesos
zone net web              # puede usar UDP y TCP
zone cpu web 10           # como mucho 10 de cada 20 ticks (50%)
zone ls                   # cuota y uso: cpu=10/20 tot=<ticks>
trace filter zone 1       # (desde el shell) solo los eventos de esa zona
zone destroy web
```

La observabilidad de una zona es de la zona global: el shell (`trace`,
`trace filter zone <n>`) o un programa de la global (syscalls 23 y 24). Desde
DTRACE-01 ninguna otra zona usa el trazador, ni para leer sus propios
eventos: la 23 y la 24 dan `TRACE_E_DENIED` (-70) aunque estén en la máscara, y
`zone trace` ya no existe (ver `trace.md`).

## Cuota de CPU (FS-04, etapa 7)

`zone cpu <nombre> <n>` limita la CPU de una zona: puede gastar `n` ticks del
PIT (de 1 a 20) en cada ventana fija de 20 ticks; `0` quita el límite (es el
valor de una zona nueva). `zone cpu <nombre>` muestra
`zone cpu <nombre> quota=<n>/20 tot=<ticks> cont=<ticks> thr=<veces> idle=<ticks> solo=<ticks>`.
`zone fail 11` si el nombre no existe, es `global` o `n` no es un número de
0 a 20. Poner la cuota pone en cero los contadores.

- Un tick se le cobra a la zona del proceso que corría (`zcpu_tick`, en el
  manejador del PIT con el planificador prendido).
- Con la cuota de la ventana gastada, la zona sale de la CPU en el siguiente
  tick si el otro proceso listo es de una zona que no la agotó, y no recibe
  cesiones (`yield`) de ella hasta que la ventana se renueva.
- `tot` son los ticks cobrados, `cont` los cobrados con otro proceso listo (la
  CPU que disputó) y `thr` las veces que la cuota la sacó de la CPU.
- Todo se mide en ticks, no en tiempo del anfitrión: con `-icount shift=4` el
  reparto sale igual (2/20 da `cont` de la zona acotada un 11% del de la
  otra, 392 frente a 3524 en una corrida).
- Tope duro (FS-05/1): si no hay otro proceso con cuota disponible, la CPU
  pasa a una tarea ociosa (`idle_loop` en `sched.lap`: `hlt` sobre su propia
  pila, con un marco `iretq` a anillo 0 que forja `idle_forge`). La zona
  acotada no corre, aunque esté sola, hasta que la ventana se renueva; ahí el
  PIT la reanuda. Los ticks ociosos no se cobran a nadie: se cuentan en
  `idle=` (de la zona que esperaba) y los cobrados sin otro proceso listo en
  `solo=`. Son dos procesos como máximo.
- Límite: el corte ocurre en el tick del PIT y solo si el proceso está en
  anillo 3; uno que esté dentro de una syscall en ese tick sigue hasta el
  siguiente (puede pasarse de la cuota por un tick).

La prueba es `tests/qemu_cpu_test.sh` (`make qemu-cpu-test`, normal y con
`-icount shift=4`): `zone pair za zb parcpu` con el modo `k<d>` de `parcpu`
(`src/user/parcpu.lap`, salido de `par` en OB-03 porque `par` se quedó sin
espacio): gasta CPU sin ceder hasta que el kernel le cobra `10*d` ticks.
`parcpu` lee el contador a lo sumo 2000000 veces; si no llega, sale solo y
deja un `0` en `r<pid>` de su zona (el modo `n<d>`, con 1000 lecturas, ejerce
esa salida: `n9` pide 90 ticks y no llega). La prueba lo dice
(`el contador de ticks no avanza`) en vez de esperar el plazo de 60 s. Si
llega, no escribe nada: una escritura al disco tras llegar cobraría un tick
más a la zona y rompería la cota del tope duro.

## Borrar dentro de la raíz de una zona

`zone rm nombre ruta` (solo desde el shell) borra recursivamente `ruta`, que es
relativa a `/zonas/<nombre>`. Se niega, sin tocar el disco, con
`fs rm -r refused: ...`: ruta absoluta (`ruta absoluta fuera de la zona`),
`.`, `..` o componentes vacíos (`ruta con componente vacio, . o ..`), y la ruta
vacía, que sería la raíz de la zona (`raiz de la zona`). `zone fail 11` si la
zona no existe o es `global`. `fs rm -r` desde el shell (zona global) rechaza
además `/`, `/zonas` y `/zonas/<nombre>`.

## Destruir una zona

`zone destroy nombre` (solo desde el shell, la zona 0; si no, `zone denied`):

- `zone destroyed N` y la ranura `N` queda libre para otra `zone create`;
- `zone busy` si la zona tiene procesos vivos; no cambia nada;
- `zone fail 11` si no existe, o si es `global`.

**Los archivos quedan.** `/zonas/<nombre>` y todo lo que tiene adentro
siguen en el disco. También queda su manifiesto guardado en `/etc/zonas`, si
lo tenía (ZONA-PERSIST-01): `zone load` la vuelve a cargar; `zone unsave` lo
borra. Una zona nueva con el mismo nombre vuelve a ver esos
archivos (`zone create` acepta un directorio que ya existe). Para
borrarlos hay que usar `fs rm` (archivo por archivo, el directorio vacío
al final).

Desde el shell no hay un proceso de zona vivo que pueda coincidir con el
comando, porque `zone exec` y `zone pair` bloquean el shell hasta el
final. Por eso el caso `busy` se prueba desde un proceso de la zona 0
con la syscall 27: `zone destroy` hecha por un programa de la global
(`zone pair global dz par`, modo `d` de `par`, con `/g` = `d` y
`/zonas/dz/q` = `w`; `dz` necesita `zone sched dz` para ceder la CPU),
mientras otro proceso de `dz` está vivo.

| Syscall | Qué hace | Máscara |
|---|---|---|
| 27 `zone_destroy` | el nombre está en `0x401800`. Imprime `zone busy` o `zone destroyed N`. 0, `-16` si tiene procesos vivos, `-11` si no existe o es la global | solo la zona 0 (una zona la niega con -1 y suma `niega`) |

## Dos zonas a la vez (OB-02)

```
zone sched nombre            agrega las syscalls 4 (yield), 25, 26 y 28 a la máscara
zone par                     escribe el programa par (src/user/par.lap)
zone pair za zb programa     dos copias del programa, a la vez
```

`zone pair` pone la copia 1 (pid 1) en la zona `za` y la 2 (pid 2) en la
`zb`; pueden ser la misma zona o la global (`global`). Las reparte el
planificador, por `yield` y por el PIT. Al terminar imprime
`zone pair sw n=… chg=… yield=… timer=…`: `n` son los cambios de contexto
(los de `switch_to` más la salida del primer proceso con el otro vivo),
`chg` cuántos cambiaron la zona activa, `yield` y `timer` los motivos de
los de `switch_to`. También comprueba que no quedó ni una página ni una
zona con cupo (`zone pair ok`, o `zone leak`).

Cada cambio de contexto pasa por `zone_note_switch` (`sched.lap`): cuenta, y
si la zona activa (la del proceso que corre) cambia deja `zone-switch`
(sonda 18) con la zona que sale en `a` y la que entra en `b`, y el pid del
que sale. La salida de un proceso con el otro vivo no pasa por `switch_to`:
cuenta como cambio y deja `zone-switch`, pero no `switch`.

`par` en modo `y` (el archivo `q` de la zona, o `y` si no se puede leer)
cede la CPU 6 veces. Cada zona lee su modo de `q` en su propia raíz
(`/zonas/<zona>/q`); la zona global lo lee de `/g`. Modo `d`: la global
destruye la zona `dz` (ver arriba).

## Procesos de otras zonas (OB-02, etapa 7)

Un proceso de una zona distinta de 0 no ve, no señala y no traza a los
procesos de otra zona. La zona global lo ve todo. Hay dos syscalls nuevas y
las de trazas se acotan:

| Syscall | Qué hace | Máscara |
|---|---|---|
| 25 `proc_stat(pid)` | `(pid << 8) \| (zona << 4) \| estado` (1 listo, 2 corriendo, 4 dormido); `pid` 0 es el propio | `zone sched` |
| 26 `proc_kill(pid)` | da de baja a otro proceso: sus páginas y su cupo de zona vuelven. `-22` si es el propio | `zone sched` |
| 28 `cpu_ticks` | ticks que el kernel ha cobrado a la propia zona (el `tot` de `zone cpu`); solo lee el contador propio. Los programas de prueba lo usan para gastar CPU por ticks y no por vueltas | `zone sched` |
| 23 `trace_ctl`, 24 `trace_read` | solo la zona global (DTRACE-01): fuera de ella, cualquier operación da `TRACE_E_DENIED` (-70), antes de mirar la máscara; deja `zone-deny` con `b` = 5 y suma `niega` | ninguna (un manifiesto no las puede pedir) |
| 33 `www_read(buf, max, off)` | HTTP-02: lee `<raíz de la zona>/www/<ruta>` (la ruta en la página de E/S + `0x800`); nunca sale de esa `/www`. Ver docs/red.md, «HTTP-02» | `syscalls=...,33` en el manifiesto; `zone create` no la da. Sin ella, -1 como cualquier otra (y httpd sirve la página de siempre en `/`) |
| 34 `obs(tipo, buf, max)` | HTTP-02: resumen de zonas o del FS v2 (`/zonas`, `/fs` de httpd). Solo la zona global: fuera da -1 (máscara), suma `niega` | ninguna (un manifiesto no la puede pedir) |

`zone sched nombre` agrega 4, 25, 26 y 28. Una zona nueva no tiene ninguna.
Antes de DTRACE-01, `zone trace nombre` agregaba 23 y 24 y la zona leía sus
propios eventos; se quitó (ver `trace.md`, «Cambio de semántica»).

Etapa 4: `zone fork nombre` agrega 3 (getpid), 29 (fork), 30 (exec) y 31
(wait); ver `docs/exec.md`, "Procesos: fork, exec y wait". Sin ella, fork en
una zona da `-1` (la negación de siempre), que no se confunde con ningún
`FORK_E_*`. El hijo de un fork queda en la zona del padre: cuenta en su tope de
procesos (`FORK_E_NPROC`) y de páginas (`FORK_E_QUOTA`). Un exec desde una zona
resuelve el nombre en la raíz de la zona, como las syscalls 6 y 7.

Un pid que existe en otra zona y uno que no existe dan lo mismo: `-3`, sin
distinguirse. Si existe, el intento deja `zone-deny` (sonda 19) con `a` =
syscall (25 o 26) y `b` = 4, con el pid y la zona de quien lo
intentó; no suma `niega` ni `fuga`. La 23 y la 24 desde una zona dejan
`zone-deny` con `b` = 5 y sí suman `niega` (DTRACE-01).

La prueba es `tests/qemu_iso_test.sh` (`make qemu-iso-test`, también en
`make qemu-test`), con dos copias del programa `par` (`zone pair`, modos
`c`, `s` y `g`): entre `za` y `zb`, 12 intentos negados por proceso (25 y
26 del otro con `b` 4; diez de la 23 y la 24, propias o ajenas, con -70 y
`b` 5), los permitidos con la propia zona, la misma zona dos veces (se ven y
uno mata al otro; el único `zone-deny` es la lectura de la traza, -70) y la
global contra `za` (ve, lee la traza de esa zona y la mata). En los tres `zone pair ok`: no queda una página ni un
cupo.

`max` (en `zone ls`) es la marca de agua de `pag`: lo más alto que llegó
la zona desde que se creó. Nunca pasa de `cap`; si pasara, la cuota falló.

## Errores del programa

| Código | Qué pasó |
|---|---|
| -1 | syscall fuera de la máscara (denegación) |
| -70 | syscall 23 o 24, el trazador: solo la zona global (`TRACE_E_DENIED`, DTRACE-01) |
| -80 | syscall 35, `mem_stat`: solo la zona global (`MSTAT_E_DENIED`, COW-01) |
| -2 | quiso cambiar de zona |
| -7 | el archivo no existe en la raíz de la zona (inexistente) |
| -9 | largo fuera de 1..64 |
| -12 | el nombre no termina en NUL, para la zona 0 (una zona recibe -13) |
| -13 | ruta que sale de la raíz de la zona (denegación de ruta, `ZONE_E_ESCAPE`) |
| -16 | `zone_destroy`: la zona tiene procesos vivos |
| -42 | página sobre el tope de la zona (cuota, `ZONE_E_QUOTA`) |

Hasta ZONAS-01, -1 decía tres cosas (máscara, cuota y ruta): un programa
no podía distinguir «no te dejo» de «no te queda». Ahora cada hecho tiene
su código.

## Prueba

`make qemu-test` crea las zonas `a` (raíz `/zonas/a`, 12 páginas) y `b`
(`/zonas/b`). `zone exec a ztest` tiene que imprimir, en orden,
`zone fs ok`, `zone fs denied`, `zone fs denied create`,
`zone syscall denied`, `zone syscall flood denied`, `zone quota ok`,
`zone quota hold` y `zone escape denied`. El archivo queda como
`/zonas/a/n` (el programa pidió `n`). `fs cat n` no lo encuentra. Las dos líneas
`zone mem` tienen el mismo número: la memoria libre global volvió al
valor de antes. Si falta una línea, el script termina en 1.

## Pruebas adversarias (SG-01, parte 1)

El programa `src/user/zona.lap` y el script intentan romper la zona a
propósito. Una línea `zone ...` del programa sale solo si todos los
intentos de su grupo fueron negados; además el script revisa lo que el
programa no puede mentir: los contadores del kernel y el disco. (La
syscall 1 deja a un programa imprimir cualquier texto, así que las
líneas solas no prueban nada.)

| Ataque | Cómo se niega | Lo que revisa el script |
|---|---|---|
| (a) `c` (archivo de la zona 0): no existe en `/zonas/a` | -7 | `fs cat c` sigue vacío |
| (a) `..`, `../`, `../c`, `a/../b`, `.`, `c/`, `x//y`, `/x`, `/zonas/zb/x`, vacío, byte alto, espacio, 16 sin NUL (13 nombres, dos syscalls cada uno) | -13 y `niega` | `niega=91` (64 + 26 + 1); `fs ls` de la raíz antes y después: igual; `fs cat zbx` y `fs cat x` dan `fs fail 7` |
| (a) largo 0, 65, -1 (escritura) y -1 (lectura) | -9 | igual |
| (a) `zone create` con la forma vieja de prefijo (`c za 5`), tope 0, 5000 o -5, nombre repetido | `zone fail 11` | siete `zone fail 11` y solo tres `zone created` |
| (b) pedir páginas pasado el tope, 40 veces más | -42 | `zone ls`: `max=12` (llegó al tope, no lo pasó), `pag=0` al salir |
| (b) zona de 1 página: no cabe ni armar el proceso | `zone fail 6` | `max=1`, `pag=0`, `proc=0/`; la memoria libre es la misma antes y después de cada intento (7 líneas `zone mem` iguales) |
| (b) la zona `b` | no se toca | `pag=0 niega=0 fuga=0 max=0` |
| (c) las 58 syscalls del 0 al 63 fuera de la máscara (la 27 incluida), más 64, 1000, 2^32+1, 2^32+2 y -1 | -1 | 64 de las 91 de `niega` (con el `rax=2` de la prueba vieja); sin `user leak`, `getpid`, `nx ok sched`, `hh ok sched` ni `X` en la salida |
| (c) cambiar de zona hacia 0, 1, 2, 7 y -1 | -2 | `fuga=5` |

2^32+1 sirve para ver si el kernel recorta el número a 32 bits: eso
sería la syscall 1 con `rdi=88` y saldría una `X`.

El archivo de prueba tiene que caber en 4080 bytes (`mkaxe.sh`). `zona`
pesa 3680 (límite 4080); `ataque` pesa 1648.

## Pruebas adversarias (SG-01, parte 2)

`src/user/ataque.lap` hace un ataque por corrida, en una zona `k`
(`zone create k 12`). El modo está en el archivo `q` de la zona (el
shell lo escribe con `fs write /zonas/k/q N`); `zone atk` planta el programa
como `zatk`. Cada ataque tiene que terminar con la línea
`user killed pid=1 vec= err= addr=` del kernel, sin `atk survived`, con
`zone exec ok` (el shell recupera el control), sin `zone leak`, y la zona
queda con `pag=0` y `proc=0/`.

| Modo | Ataque desde anillo 3 | Resultado |
|---|---|---|
| 1 / 2 | leer / escribir `0xFFFFFFFF80400000` (texto del kernel) | #PF `err=0x5` / `0x7` |
| 3 / 4 | leer / escribir `0xFFFF800000001000` (alias alto de las tablas) | #PF `0x5` / `0x7` |
| 5 | leer `0x1000` (identidad baja, tablas) | #PF `0x5` |
| 6 | ejecutar la página de E/S (`0x401800`, NX; antes de EX-04 era también la pila) | #PF `0x15` |
| 7 | ejecutar la página pedida con la syscall 8 (`0x402000`, NX) | #PF `0x15` |
| 8 | escribir su página de código (solo lectura) | #PF `0x7` |
| 9 | ejecutar el texto del kernel | #PF `0x15` |
| a | leer una dirección no canónica | #GP (vec 13) |
| b | leer una página de usuario inexistente (`0x500000`) | #PF `0x4` |
| u | `ud2` | #UD, vec 6, sin código de error, addr = RIP de `ud2` |
| z | `INT64_MIN / -1` (`/` tiene guarda para `x / 0`) | #DE, vec 0, addr = RIP del `idiv` |
| r | `div_raw(1, 0)` (divisor cero sin guarda) | #DE, vec 0, addr = RIP del `idiv` |
| m | `rem_raw(1, 0)` (divisor cero sin guarda) | #DE, vec 0, addr = RIP del `idiv` |
| i | `int 3` | #GP vec 13 `err=0x1a` (3·8+2): la puerta 3 es DPL 0, no #BP |
| s | recursión sin fin (EX-04) | #PF `0x6` en `0x40Exxx`: cae en la guarda de la pila |
| t | leer el primer byte de la guarda `0x40E000` (EX-04) | #PF `0x4` en `0x40E000` |
| v | `rsp` en `0x40E800` y un `push` (EX-04) | #PF `0x6` en `0x40E7F8` |
| y | marco local de 8 KiB (`let b: [u8; 8192]`, EX-07) | #PF `0x4` en `0x40Exxx`: el sondeo de v0.44.2 toca la guarda antes de que corra el cuerpo |

**Bug encontrado y arreglado.** Antes de este cambio, el modo 1 (y todos
los demás) paraba la máquina: un proceso de `exec` o de zona no tiene
punto de recuperación (`proc_rec0/1` solo los arma la prueba `sched`), y
`note_user_fault` imprimía `pf-cross norec` y hacía `hlt`. Se corrió la
prueba contra el kernel sin el arreglo: el serial termina en
`atk 1` / `pf-cross norec` y el shell no vuelve. El #GP de anillo 3 era
fatal por la misma vía (`cpu_fault`). Arreglo: `user_fault_rec` y
`user_kill` en `sched.lap`, y `exc13` con marco en `idt.lap`. El proceso
muere como en `exit` (devuelve páginas y cupo de la zona). Los #PF con
registro de recuperación (la prueba `sched`) no cambian.

**(e) Punteros de usuario.** Hoy ninguna syscall recibe un puntero: el
nombre y los datos se leen de `0x401800` y `0x401C00`, direcciones fijas
del propio proceso, y `rdi` es un largo o un carácter. No hay superficie
de «puntero de usuario hacia el kernel» que probar tal cual. Lo que sí se
probó (modo `d` y `exec kentry`):

- largos que son punteros del kernel (`0xFFFFFFFF80400000`,
  `0xFFFF800000001000`, `2^63-1` en la syscall 6; los dos primeros y
  `1<<63` en la 7): `-9`. La lectura con un largo positivo enorme se
  recorta a 64 y devuelve 1 (el archivo mide 1 byte), sin copiar de más;
- punteros del kernel en `rsi` y `rdx`: el kernel no los usa, la lectura
  sigue dando el mismo byte;
- un AXE1 cuya cabecera pone la entrada en `0xFFFFFFFF80400000`
  (`kentry`, el único valor que llega del disco): `exec bad entry`, tanto
  con `exec` como con `zone exec`, sin `run begin`.

Si alguna syscall pasa a recibir un puntero, hay que agregar la
validación (rango de usuario) y un ataque nuevo.

**Límites.** Las excepciones de anillo 3 distintas de #PF y #GP (#UD,
#DE, …) siguen entrando a `cpu_fault` y deteniendo el kernel; se leyó el
código, no se probó, y no se arregló (fuera de alcance de memoria).
La dirección absoluta de 64 bits se trunca en el compilador; ver
`docs/PEDIDOS_COPIHUE.md`.

**Estado:** `make qemu-test` termina en 0 en QEMU con estas pruebas y las
de la parte 1 (ver CHANGELOG).

## Excepciones de CPU de anillo 3 (SG-02)

Todo vector que no sea #PF pasa por `user_exc` (`idt.lap`). Con `CS & 3 == 3`
y el planificador prendido llama a `user_kill`, el mismo camino de #PF y
#GP: imprime `user killed pid= vec= err= addr=` (addr = RIP), da de baja
al proceso como `exit` (páginas y cupo de zona) y sigue el otro proceso o
el shell. Sin planificador (comando `user`) informa y vuelve al shell
(`user blocked`; esa rama no se probó para los vectores que no son #PF). Con `CS & 3 == 0` sigue siendo `cpu_fault`: imprime
`exception: vector …` y detiene el kernel. Siguen fatales aunque vengan de
anillo 3: NMI (2, externa), #DF (8) y #MC (18), abortos que no se pueden
atribuir al proceso ni reanudar.

Probados en QEMU (modos u, z, i arriba; `make qemu-test` exige vector y
error exactos, el RIP dentro del programa y que los bytes de
`build/ataque.axe`, tras su cabecera AXE1 de 16 bytes, en ese RIP sean la instrucción esperada): #UD, #DE y
#GP (por `int 3`). Cubiertos por el mismo `user_exc` pero **sin prueba**:
#DB, #BP, #OF, #BR, #NM, #TS, #NP, #SS, #MF, #AC, #XM/#VE/#CP/#HV/#VC/#SX
y los reservados. Motivos: `into` y `bound` no existen en 64 bits (darían #UD
y ese vector ya está probado con `ud2`); `int 3` (CD 03) de anillo 3 da #GP por la puerta DPL 0, y el opcode CC no se probó;
#NM y #MF necesitan CR0.TS/EM/NE que el kernel no prende; #AC necesita
CR0.AM; #XM necesita CR4.OSXMMEXCPT; #SS por RSP no canónico: QEMU 11.1.3
entrega #GP (`vec=13 err=0x00000000`, RIP en el `push`), no #SS, así que
esa prueba no distingue el vector y se descartó.


## Red (RD-01)

Las syscalls 12..16 (UDP) y 17..22 (TCP), ver `red.md`, no están en la máscara de una
zona nueva: devuelven -1 y suman `niega`, como cualquier otra fuera de
la máscara. `zone net nombre` (solo desde la zona 0) agrega esos once
bits. Probado en `tests/qemu_udp_test.sh`: la zona sin red imprime
`udp denied` (el `bind` dio -1) y su `niega` queda en 1 o más; la zona con
`zone net` hace el eco UDP. Lo mismo para TCP en `tests/qemu_tcp_test.sh`
(`tcp denied`, y con `zone net` el eco TCP).

## Zonas con manifiesto (ZONAS-01)

Al estilo de las zonas de Solaris: una zona se describe en un archivo, se
crea, se arranca, se detiene y se vuelve a arrancar, con estado visible y
límites que el kernel hace cumplir. Va encima de las zonas de arriba (las
mismas 8 ranuras, la misma raíz, cuota y máscara); el código está en
`src/kernel/copihue/zman.lap`.

### Manifiesto

Un archivo de texto del disco de datos, una clave por línea, `clave=valor`
sin espacios alrededor del `=`. Las líneas vacías y las que empiezan con
`#` no cuentan. Hasta **256 bytes** el archivo y **80 bytes** una línea; una
clave de hasta 15 bytes.

| Clave | Valor | Si falta |
|---|---|---|
| `name` | 1 a 8 letras o dígitos (como `zone create`) | obligatoria |
| `program` | AXE de la raíz global, 1 a 15 bytes de 33..126, sin `/` | obligatoria |
| `mem` | tope de páginas, 1..4096 | 16 |
| `cpu` | cuota en ticks por ventana de 20, 1..20 (la de `zone cpu`) | sin cuota |
| `cputot` | tope total de ticks desde el arranque, 1..100000 | sin tope |
| `syscalls` | lista `n,n,...` de syscalls permitidas | `1,5,6,7,8` |
| `base` | directorio del que la raíz nace como clon | raíz vacía |
| `ip` | IP local de la zona, `A.B.C.D` (ZONAS-IP, ver «IP por zona»); se cambia después con `zone ip` (ZONA-NET-01) | sin IP: la zona no tiene red |
| `procs` | tope de procesos vivos o zombis de la zona, 1..8 (`NPROC`; SCHED) | 2 |
| `dquota` | cuota de bloques en disco de `/zonas/<nombre>`, 1..1024 (ZONA-QUOTA-01, ver «Cuota de disco»); otro valor: 80 | sin tope |
| `restart` | política de reinicio automático: `never`, `on-failure` o `always` (SMF-01, ver «Supervisión y reinicio»); otro valor: 86 | `never` |
| `max_restarts` | reinicios automáticos seguidos antes de `maintenance`, 0..64 (SMF-01); otro valor: 87 | 3 |
| `service` | otro programa de la zona, con las reglas de `program` (47 si no); **repetible**, hasta 3 líneas (con `program`, 4 servicios: 92 si pasa), sin repetir `program` ni otro `service` (93), en cualquier lugar del archivo (ZONA-SVC-01, ver «Varios servicios por zona») | un solo programa |

`syscalls` admite 1, 3..8, 12..22, 25, 26 y 28..31. No admite las que son de
la global o de las demos: 0, 2 (`user leak`), 9 (cambiar de zona), 10, 11, 23
y 24 (el trazador, DTRACE-01), 27 (`zone_destroy`), 32 (`zone_ctl`) ni
ninguna desde 33. Una lista reemplaza
la máscara por defecto: si no lleva 5, el programa no puede hacer `exit` y
termina cuando lo retira el kernel (tope total) o un `halt`.

Un valor numérico son solo cifras (`-1` es «no numérico»); 0 es «límite
cero» y pasar el máximo es «límite enorme», aunque tenga 20 cifras (no
desborda: a las 9 cifras ya es enorme).

Para escribir un manifiesto desde el shell, `fs append <ruta> <texto>`
agrega el texto y un salto de línea (crea el archivo si falta; hasta 1024
bytes):

```
fs mkdir /m
fs append /m/web name=web
fs append /m/web program=parcpu
fs append /m/web mem=16
fs append /m/web cpu=10
fs append /m/web cputot=30
fs append /m/web base=/img
zone create /m/web
```

### Comandos

Del shell de la zona 0, como los demás `zone`.

```
zone create <manifiesto>   lee y valida; la zona queda defined
zone boot <nombre>         corre el programa del manifiesto; running
zone boot <nombre> bg      lo mismo, y el prompt vuelve en el acto (ZONAS-IP)
zone halt <nombre>         retira sus procesos; halted
zone list                  estado, memoria, ticks e IP de cada zona viva
zone ctl                   escribe el programa de prueba zctl
zone red                   escribe el programa de prueba zred (ZONAS-IP)
```

`zone create` con un solo argumento es la forma de manifiesto; con dos
(`zone create nombre paginas`) sigue siendo la de siempre, sin manifiesto.
Una zona sin manifiesto no se arranca con `zone boot` (`zone fail 50`), y a
una zona con manifiesto no se le aplican `zone exec`, `zone net`,
`zone sched`, `zone fork` ni `zone pair` (`zone fail 59`): su
máscara y su programa son los del manifiesto.

`zone boot` hace lo de `zone exec`: arma el proceso en la zona y el shell
espera hasta que se van todos los procesos de la corrida. Termina con

```
zone boot end <nombre> estado=<estado> pag=<páginas que le quedan>
```

(`pag` tiene que ser 0; si la memoria libre no vuelve al valor de antes,
sale `zone leak`). Antes de arrancar, los contadores de CPU de la zona
vuelven a 0: el tope total cuenta desde cada arranque.

`zone list` da una línea por zona viva:

```
zone list <id> <nombre> estado=<e> mem=<usadas>/<tope> max=<marca> cpu=<cuota>/20 ticks=<cobrados>/<tope total o -> prog=<programa o -> ip=<IP o ->
```

`ip=` (ZONAS-IP) es la IP local: `10.0.2.15` en la global, la `ip=` del
manifiesto, `-` en una zona con manifiesto sin IP y en una zona sin
manifiesto sin `zone net`; una sin manifiesto con `zone net` muestra la de
la global, que es la que usa.

**El shell no es un proceso.** Con `zone boot <nombre>` (sin `bg`) el shell
espera dentro del comando hasta que se van los procesos, así que desde ahí
`zone halt` solo alcanza zonas que no corren (`zone fail 45`). Para detener
una zona en marcha desde el shell está `zone boot <nombre> bg` (ZONAS-IP,
ver «Zonas en segundo plano»). Y, desde un programa de la zona global, la
**syscall 32 `zone_ctl(op)`**, que ningún manifiesto puede pedir. El nombre
va en la página de E/S + 0x800, como en la 27:

| op | Qué hace | Devuelve |
|---|---|---|
| 1 boot | arma el programa del manifiesto en la ranura de proceso libre; la zona pasa a running | 0, -30, -50, -44 (ya running), -88 (maintenance, SMF-01), -54 (sin ranura de proceso), -51/-52/-53 (programa), -55 (no cabe) |
| 2 halt | retira los procesos de la zona; halted | 0, -30, -50, -45 (no corre) |
| 3 estado | `zone_st`: 0 sin manifiesto, 1 defined, 2 running, 3 exited, 4 halted, 5 cpu-stopped, 6 maintenance (SMF-01) | ≥ 0, o -30 |

Otra op: -22. Nombre sin NUL: -12. Desde una zona que no es la global (o
sin planificador): -2. `src/user/zctl.lap` (`zone ctl`, `exec zctl`) la
usa.

### Estados

| Estado | Cómo se llega | Qué se puede hacer |
|---|---|---|
| `defined` | `zone create <manifiesto>`; sigue así si un `boot` no llegó a armar el proceso | `boot`, `destroy` |
| `running` | `boot` | `halt` (syscall 32, o el shell con la zona en segundo plano); `destroy` da `zone busy` |
| `exited` | el último proceso salió solo, o murió por un fallo de CPU | `boot`, `destroy` |
| `halted` | `halt` | `boot`, `destroy` |
| `cpu-stopped` | el kernel la detuvo por pasar `cputot` | `boot` (contador en 0), `destroy` |
| `maintenance` | SMF-01: falló con su política de reinicio agotada (`max_restarts`), o un reinicio automático no pudo armar el programa | `zone clear` (vuelve a `defined`), `destroy`; `boot` da 88 |

`halt` no es `destroy`: la zona sigue con su nombre, su raíz, su manifiesto
y su ranura; sus procesos se van y sus páginas, tablas y cupo de procesos
vuelven (`zone halted <nombre> pag=0`). `zone destroy` libera la ranura.
En `zone list` la global sale como `global` y una zona sin manifiesto como
`sin-manifiesto`.

### Límites

**Memoria.** `mem` es el tope de páginas de la zona (`zone_cap`), el de
siempre: cuenta todos los marcos de la zona, también los del programa
armado. Una syscall 8 sobre el tope da **-42**; si el tope no alcanza ni
para armar el proceso, `zone boot` da `zone fail 55` y la zona sigue
`defined`.

**CPU, cuota por ventana.** `cpu` es la cuota de `zone cpu` (ver «Cuota de
CPU»): con la cuota agotada la zona sale de la CPU hasta la ventana
siguiente. Eso frena, no detiene.

**CPU, tope total.** `cputot` es explícito y aparte: los ticks que el PIT
le cobra a la zona desde que arrancó. En el tick en que `zcpu_tot` llega a
`cputot` (`zm_cpu_charge`, desde `zcpu_tick`) la zona pasa a `cpu-stopped`
y sus procesos se retiran (`zm_cpu_reap`, desde `timer_should_switch`, o desde `bg_tick` con zonas en segundo plano, también mientras el shell corre `spin`; ver «Planificador apropiativo»): los
que no corren, en ese mismo tick; el que corre, en el primer tick en que
está en anillo 3 (dentro de una syscall sigue hasta salir, y esos ticks
también se cobran: por eso la prueba admite de 30 a 35 con `cputot=30`), o
en el acto si esperaba en la tarea ociosa con la cuota de la ventana
agotada. Cada proceso retirado imprime

```
zone cpu-stopped <nombre> pid=<pid> ticks=<cobrados>/<cputot>
```

y sale con código 300 (`EXIT_CPUSTOP`, fuera de los 256..287 de un fallo).
Se reanuda con `zone boot`, que pone el contador en 0.

### Raíz

Sin `base`, la raíz es `/zonas/<nombre>`, igual que en `zone create` (si el
directorio ya existe, sirve). Con `base=<directorio>`, `/zonas/<nombre>` no
puede existir y nace como **clon** del directorio base (`fs_clone_dir` en
`fs.lap`): una entrada nueva que apunta al mismo inodo que la base. No se
copia ningún bloque de datos; solo se reescriben los directorios de la
cadena del destino. Sirve porque el fs nunca escribe en su lugar: un cambio
bajo cualquiera de los dos nombres arma bloques nuevos hasta la raíz y el
otro sigue viendo los viejos; `fs_gc` libera por alcanzabilidad, así que un
bloque compartido vive mientras alguno lo alcance. La prueba lo ve con
`fs stat`: el archivo de la base y el de la raíz clonada tienen el mismo
`ino`, y escribir en la zona no cambia la base.

La raíz no se puede escapar: ver «Raíz propia» (ruta afuera -13, archivo
inexistente dentro -7). El programa del manifiesto se lee de la raíz
global, como en `zone exec`.

### Códigos

`zone fail <n> <nombre>` en el shell; la syscall 32 devuelve los suyos con
signo menos. Son 30..63, más 66 y 67 (SCHED) y 68..79 (ZONA-PERSIST-01, ver
«Persistencia de manifiestos»), y 80 (ZONA-QUOTA-01, ver «Cuota de disco»), y 84 y 85 (ZONA-NET-01, ver «IP exclusiva con zone ip»), y 86..89 (SMF-01, ver «Supervisión y reinicio»), y no se cruzan con los `zone fail` viejos (4, 6, 11,
16), que siguen siendo de `zone create nombre paginas`, `zone exec` y
compañía. Son el canal del shell y de la 32: no se confunden con los
códigos de las syscalls 6, 7 y 8 de una zona (-13, -7, -42, -122), que son otro
camino (la 32 nunca devuelve -42 ni -13).

| n | nombre | cuándo |
|---|---|---|
| 30 | `zona-inexistente` | boot/halt de un nombre que no es una zona (o sin nombre) |
| 31 | `manifiesto-inexistente` | el archivo no existe (o falta la ruta) |
| 32 | `manifiesto-ilegible` | el fs no lo pudo leer (p. ej. es un directorio) |
| 33 | `manifiesto-largo` | más de 256 bytes, o una línea de más de 80 |
| 34 | `linea-sin-igual` | una línea sin `=` |
| 35 | `clave-desconocida` | clave que no es de la tabla, o de más de 15 bytes |
| 36 | `clave-repetida` | la misma clave dos veces |
| 37 | `valor-no-numerico` | `mem`/`cpu`/`cputot`/`procs` con algo que no es cifra; `syscalls` vacía o con un elemento vacío |
| 38 | `falta-name` | sin `name` |
| 39 | `falta-program` | sin `program` |
| 40 | `nombre-invalido` | `name` de 9 o más, o con algo que no es letra o dígito |
| 41 | `nombre-duplicado` | ya hay una zona con ese nombre |
| 42 | `limite-cero` | `mem`, `cpu`, `cputot` o `procs` en 0 |
| 43 | `limite-enorme` | `mem` > 4096, `cpu` > 20, `cputot` > 100000, `procs` > 8 |
| 44 | `zona-activa` | boot de una zona running (syscall 32) |
| 45 | `zona-no-corre` | halt de una zona que no está running |
| 46 | `sin-ranuras` | las 8 ranuras están ocupadas |
| 47 | `programa-invalido` | `program` vacío, de más de 15 bytes, con `/` o bytes fuera de 33..126 |
| 48 | — | **retirado** en ZONAS-IP: era `ip-no-soportada` (la clave `ip` se rechazaba). Ya no sale nunca y no se reutiliza |
| 49 | `syscall-no-permitida` | `syscalls` con un número que un manifiesto no puede pedir |
| 50 | `zona-sin-manifiesto` | boot/halt de la global o de una zona sin manifiesto |
| 51 | `programa-inexistente` | el AXE de `program` no está en el disco |
| 52 | `programa-ilegible` | el fs no lo pudo leer |
| 53 | `programa-mal-formado` | la cabecera AXE no es válida |
| 54 | `sin-proceso-libre` | la zona llegó a su tope de procesos (`procs`). Hasta SCHED también salía con la tabla de procesos llena y con `zone boot` sin `bg` con una zona en segundo plano: ahora son 66 y 67 |
| 55 | `sin-memoria` | el proceso no cabe en `mem` (o en la memoria del sistema) |
| 56 | `base-invalida` | `base` vacía, de más de 63 bytes, `/`, o algo que no es un directorio |
| 57 | `raiz-existe` | con `base`, `/zonas/<nombre>` ya existe |
| 58 | `raiz-error-fs` | el fs falló al crear la raíz |
| 59 | `zona-con-manifiesto` | `zone exec/net/sched/fork/trace/pair` sobre una zona con manifiesto |
| 60 | `ip-mal-formada` | `ip` que no es `A.B.C.D` (ver «IP por zona») |
| 61 | `ip-duplicada` | `ip` de la global (`10.0.2.15`) o de otra zona viva |
| 62 | `ip-reservada` | `ip` bien escrita que no sirve de IP local: 0/8, 127/8, 224/4, 240/4, `10.0.2.2` |
| 63 | `modo-desconocido` | `zone boot <nombre> <algo>` con algo que no es `bg` |
| 64, 65 | — | sin usar (SCHED): la syscall 32 da los códigos con signo menos, y -64 (retirado) y -65 (`WAIT_E_ARG`) son de wait |
| 66 | `tabla-llena` | la tabla de procesos del kernel está llena (las 8 ranuras, vivos o zombis): `zone boot <z> bg`, y -66 en la syscall 32 (SCHED) |
| 67 | `zonas-en-segundo-plano` | `zone boot <z>` sin `bg` con zonas en segundo plano vivas (SCHED) |
| 80 | `dquota-invalida` | cuota de disco mal formada: `zone dquota <z> <algo>` fuera de 0..1024, sin cifras o con algo más; `dquota=` de un manifiesto fuera de 1..1024 (ZONA-QUOTA-01) |
| 81..83 | — | sin usar (ZONA-NET-01): -80 a -83 son de `mem_stat` (`MSTAT_E_*`) |
| 84 | `zona-en-marcha` | `zone ip <z> <a.b.c.d>` o `zone ip <z> off` con la zona `running` o con procesos (vivos o zombis): la IP no se cambia en caliente (ZONA-NET-01) |
| 85 | `ip-de-la-global` | `zone ip global ...`: la IP de la global (`10.0.2.15`) es fija (ZONA-NET-01) |
| 86 | `politica-invalida` | `zone policy <z> <algo>` o `restart=` de un manifiesto con algo que no es `never`, `on-failure` ni `always` (SMF-01) |
| 87 | `max-restarts-invalido` | `max_restarts` fuera de 0..64, sin cifras, con signo, o algo más después (`zone policy`, `max_restarts=`) (SMF-01) |
| 88 | `zona-en-mantenimiento` | `zone boot` (con o sin `bg`, o la syscall 32) de una zona en `maintenance`: antes `zone clear` (SMF-01) |
| 89 | `zona-no-en-mantenimiento` | `zone clear` de una zona que no está en `maintenance` (SMF-01) |

Hasta ZONAS-IP no tenían prueba propia 52, 53, 54 (desde el shell), 57 y
58; ahora las tiene `tests/qemu_zoneip_test.sh` (ver «Prueba de ZONAS-IP»).

### Prueba

`tests/qemu_zones_test.sh` (en `make qemu-test`): manifiesto con
`fs append`, `zone create`/`boot`/`list` con ztest (raíz, -13, -7, -42 y
`hold`), la raíz clonada de `/img` (mismo inodo, copy-on-write), parcpu con
`cpu=10 cputot=30` detenido en `cpu-stopped` entre 30 y 35 ticks y
reanudado con `zone boot`, `zctl` (syscall 32: boot, -44, halt, -45, -30,
-50, -22, reboot) y un borde por cada código de la tabla salvo los cinco de
arriba (nombre de 8 y 9, mem 0 / 4096 / 4097 / 20 cifras, cpu 0 y 21,
cputot 0 y 100001, ranuras llenas).

### IP por zona (ZONAS-IP)

Modelo shared-IP de las zonas de Solaris: una sola interfaz (la e1000), una
IP local por zona, y la zona solo ve lo suyo. La red está en `docs/red.md`,
«IP locales (ZONAS-IP)»; aquí, lo de la zona.

**La clave `ip`.** `ip=A.B.C.D`: cuatro octetos decimales separados por un
punto, cada uno de 1 a 3 cifras y de 0 a 255, **sin ceros a la izquierda**
(`010.0.2.16` se rechaza: hay quien lo lee en octal; `0` solo sí vale), de 7
a 15 bytes, solo cifras y puntos (`zm_ip`, `zman.lap`). Se valida en este
orden:

| Código | Cuándo | Ejemplos (los de la prueba) |
|---|---|---|
| 60 `ip-mal-formada` | vacía, menos de 7 o más de 15 bytes, 3 o 5 octetos, octeto vacío, de 4 cifras o de 256 o más, cero a la izquierda, algo que no es cifra ni punto | `10.0.2.256`, `10.0.2`, `10.0.2.16.1`, `010.0.2.16`, `10.0.2.1600000000000`, `ip=`, `10.0.2.a`, `10..2.16` |
| 62 `ip-reservada` | bien escrita pero no sirve de IP local: 0/8 («esta red», con `0.0.0.0`), 127/8 (loopback), 224/4 (multicast), 240/4 (reservada, con `255.255.255.255`) y `10.0.2.2` (la puerta, el único vecino de la pila) | `0.0.0.0`, `255.255.255.255`, `127.0.0.1`, `224.0.0.1`, `10.0.2.2` |
| 61 `ip-duplicada` | la de la global (`10.0.2.15`) o la de otra zona viva (de cualquier estado: la IP es de la zona mientras exista) | `10.0.2.15`; `10.0.2.16` dos veces |

Las reservadas van con código propio (62) y no dentro de mal formada: están
bien escritas, y el error es otro hecho. El kernel no conoce la máscara de
la red: `10.0.2.0`, `10.0.2.255` o una IP fuera de `10.0.2.0/24` pasan (slirp
no alcanza las de afuera).

**Aislamiento.** Un socket de un proceso de la zona queda atado a la IP de
su zona (`zone_local_ip`): `bind` (12), `listen` (17) y `connect` (19) la
usan de origen, y la entrega filtra por (IP destino, puerto). Una zona no ve
ni roba tráfico de otra ni de la global; dos zonas pueden escuchar el mismo
puerto si tienen IP distinta (la misma IP y puerto sigue siendo -98).
`bind`/`listen` admiten pedir la IP en los bits 16..47 del argumento (0 =
la de mi zona); pedir otra da **-99**.

**Zona sin IP = sin red.** Un proceso de una zona con manifiesto sin `ip=`
que pide un socket recibe **-101** (`NET_E_NOIP`), aunque su manifiesto
tenga las syscalls de red y la red esté prendida. Es distinto de **-1** (la
syscall no está en su manifiesto: negación) y de **-100** (la red está
apagada). Una zona **sin manifiesto** (`zone create <nombre> <páginas>` y
`zone net`) sigue usando la IP de la global, como antes: así siguen las
pruebas de UDP, TCP y HTTP en zonas viejas. Es una concesión de
compatibilidad: esas zonas no tienen aislamiento de red entre sí ni con la
global (ver «Lo que queda fuera»).

**ARP.** El kernel contesta ARP por la IP de una zona solo mientras está
`running`. Una zona `defined`, `exited`, `halted` o `cpu-stopped` no tiene
procesos que atiendan: no contesta ARP y lo que llega a su IP se descarta.
La respuesta ARP y todo lo que sale de un socket de la zona llevan su IP.

**`zone list`** muestra la IP (`ip=10.0.2.16`, `ip=-` sin IP).

### IP exclusiva con zone ip (ZONA-NET-01)

`zone ip <nombre> [a.b.c.d|off]` pone, muestra o quita la IP exclusiva de una
zona que ya existe, tenga o no manifiesto (`zm_ip_cmd`, `zman.lap`). Es el
mismo `zone_ip[z]` que la clave `ip=` del manifiesto: lo que diga `zone ip`
vale igual que si viniera del manifiesto (ARP, entrada, salida, `zone list`,
`zone save`). Solo desde el shell: el comando `zone` entero es de la zona
global (`cmd_zone`: `zone denied` en cualquier otro contexto), y una zona no
tiene syscall para pedirlo (la 32 no tiene op de IP). Toma `LK_ZONE` y `LK_NET`
(`cmd_locks`) y se puede usar con zonas en segundo plano (`bg_cmd_ok`).

    zone ip <nombre>            zone ip <nombre> ip=<a.b.c.d|-> local=<a.b.c.d|->
    zone ip <nombre> <a.b.c.d>  zone ip <nombre> <a.b.c.d> ok
    zone ip <nombre> off        zone ip <nombre> off ok

`ip=` es la IP exclusiva (`-` si no tiene); `local=` es la IP con la que la
zona abre sockets (`zone_local_ip`): la exclusiva si hay; si no, la de la
global (`10.0.2.15`) en una zona sin manifiesto con `zone net`, y `-` (sin red)
en una con manifiesto o en una sin manifiesto que no tiene las syscalls de red.

**Códigos**, cada hecho con el suyo, en este orden:

| Código | Cuándo |
|---|---|
| 30 `zona-inexistente` | sin nombre, o ninguna zona se llama así |
| 85 `ip-de-la-global` | la zona es `global`: su IP (`10.0.2.15`) es fija (también al solo mirar) |
| 63 `modo-desconocido` | algo más después del valor |
| 84 `zona-en-marcha` | la zona está `running` o tiene procesos (vivos o zombis): la IP no se cambia en caliente, con sockets atados a la de ahora. También con `off` |
| 60 `ip-mal-formada` | el valor no es `A.B.C.D` (las reglas de la clave `ip`, «IP por zona») ni `off` |
| 62 `ip-reservada` | 0/8 (con `0.0.0.0`), 127/8, 224/4, 240/4 (con `255.255.255.255`), la puerta `10.0.2.2` |
| 61 `ip-duplicada` | la de la global (`10.0.2.15`) o la de otra zona viva. La propia no cuenta: repetirla sirve |

Ninguna falla cambia nada. `off` deja la zona sin IP exclusiva (`zone_ip` en
0): una con manifiesto queda sin red (-101 al abrir un socket) y una sin
manifiesto vuelve a la de la global. Como la IP es la misma de la clave `ip=`,
un manifiesto nuevo (`zone create <manifiesto>`) con una IP que ya puso `zone
ip` da 61, y al revés.

**Zonas sin manifiesto.** Hasta ZONA-NET-01 una zona de `zone create <nombre>
<páginas>` usaba siempre la IP de la global. Con `zone ip` tiene la suya:
`zone_local_ip` la devuelve, y `net_ip_live` la da por viva (contesta ARP y
recibe) mientras la zona exista y tenga las syscalls de red (`zone net`); sin
ellas no contesta. Sin `zone ip` todo sigue como antes (100 % compatible).
Una zona con manifiesto sigue la regla de ZONAS-IP: su IP solo está viva en
`running`; `defined`, `exited`, `halted` y `cpu-stopped` no contestan ARP.

**Cambio en frío.** Con la zona sin procesos no hay sockets suyos; las
conexiones TCP huérfanas (TIME_WAIT y compañía) que quedaron en la IP vieja se
sueltan (`tcp_drop_lip`), para que otra zona que la tome no las herede. La red
está en `docs/red.md`, «IP exclusiva por zona (ZONA-NET-01)», con el segundo
candado de entrega y envío (`net_sock_zone_ok`) y las líneas `net ip` de `net
stat`.

**Dónde se ve.** `zone ip <nombre>`; `zone list` (`ip=`, como siempre);
`zone ls` agrega ` ip=<a.b.c.d>` al final de la línea de una zona con IP
exclusiva (sin IP, la línea es la de antes); `net stat` (`net ip <id> <nombre>
<a.b.c.d> viva=<0|1>`); `zone show` (`ip=`).

**Persistencia.** `zone save <nombre>` escribe la IP en `/etc/zonas/<nombre>`
(`ip=a.b.c.d`, o `ip=-` sin IP) y `zone load` (o el autoload al arrancar) la
restaura. Solo las zonas con manifiesto se guardan (`zone save` de una sin
manifiesto da 50): la IP de una zona sin manifiesto vive hasta el reinicio. Un
manifiesto guardado sin línea `ip=` (escrito a mano, o de un formato anterior)
carga sin IP exclusiva (ver «Formato (versión 1)»).

### Prueba de ZONA-NET-01

`tests/qemu_zonanet01_test.sh` (`make qemu-zonanet01-test`, también en `make
qemu-test`): dos arranques de QEMU sobre el mismo disco, con hostfwd UDP al 7777
de `10.0.2.21` (za), `10.0.2.22` (zb), `10.0.2.15` (la global), `10.0.2.23` (zc,
sin manifiesto) y `10.0.2.24` (nadie), y captura pcap. Cubre: cada código de
`zone ip` (30, 85, 61, 62, 60, 63, 84); `zone ip` en zonas con manifiesto sin
`ip=` y en una sin manifiesto (udpeco en zc contesta por `10.0.2.23`; con `off`
calla); za y zb en segundo plano con `zeco` (`src/user/zeco.lap`, `zone eco`) en
el 7777 y la global con un socket del kernel en el mismo puerto (`udp kbind`):
lo de `10.0.2.21` lo contesta solo za, lo de `10.0.2.22` solo zb, lo de
`10.0.2.15` solo llega a la global, con la IP de origen correcta en el pcap y
ARP solo por IP vivas; `zone halt` apaga la IP de la zona; `zone save`, un
manifiesto guardado sin `ip=` y un reinicio real restauran `zone_ip`; `off` la
limpia. Contra la base `6a709f4` falla (no hay `zone ip` ni `zone eco`).

### Zonas en segundo plano (ZONAS-IP; SCHED)

`zone boot <nombre> bg` arma el programa del manifiesto en la primera ranura
de proceso libre, imprime `zone boot <nombre> running` y
`zone boot bg <nombre> pid=<pid>`, y vuelve al prompt en el acto. Desde
SCHED la zona corre **a la vez que el shell**: el PIT reparte la CPU entre
los dos (ver «Planificador apropiativo» abajo). Hay 8 ranuras de proceso
(`NPROC`): se pueden tener hasta 8 zonas así (o menos zonas con varios
procesos cada una); con la tabla llena `zone boot <z> bg` da
`zone fail 66 tabla-llena`, y `zone boot <nombre>` sin `bg` con alguna zona
en segundo plano viva da `zone fail 67 zonas-en-segundo-plano` (las dos
eran 54 antes de SCHED). Otra palabra en lugar de `bg` da
`zone fail 63 modo-desconocido`. `zone boot <nombre>` sin `bg` no cambió:
bloquea hasta el fin y termina con `zone boot end`.

`zone halt <nombre>` retira sus procesos con IF en 0 (la IRQ de red toca los
mismos sockets que `release_proc` cierra), libera páginas, tablas y cupo, y
la zona queda `halted`:

```
zone bg end <nombre> estado=halted pag=0
zone halted <nombre> pag=0
```

`zone bg end <nombre> estado=<e> pag=<n>` sale cada vez que se va el último
proceso de una zona en segundo plano (`exited` si salió solo, `halted`,
`cpu-stopped`). Cuando no queda ninguna, el modo termina con
`zone bg fin mem=<libre> antes=<libre al arrancar la primera>` y, si no
cuadran, `zone leak`. Lo que escribe una zona sale en su propia línea, y el
prompt con lo que se estaba tecleando vuelve a salir debajo.

Con zonas en segundo plano solo pasan los comandos que no arman procesos en
primer plano ni tocan el planificador o la red: `help`, `echo`, `ticks`,
`irqs`, `spin`, `ps`, `rep` y `lock`; `zone list`, `ls`, `halt`, `boot`,
`cpu`, `create` y `destroy`; `fs cat`, `ls`, `stat` y (SHELL-PREEMPT, con el
candado del fs) `write`, `append`, `create`, `mkdir`, `rm`, `scrub`, `check`,
`bigw` y `bigr`; `disk rd`; `net stat`, `udp stat` y `tcp stat` y (RED-04,
con el candado de la red) `net ping`, `net arp`, `udp plant` y `tcp plant`.
Siguen exclusivos los de red que reinician o apagan el e1000 compartido o la
tabla de sockets de todos: `net`, `net up`, `net down`, `net hold`,
`udp test`, `tcp test` y `tcp fault` (docs/red.md, «Candado LK_NET»). Los demás
(entre ellos `fs format`, `rollback` y `migrate`, que cambian el fs entero
debajo de las zonas) responden `shell busy: zonas en segundo plano` y no hacen
nada. Desde SHELL-PREEMPT los procesos siguen corriendo mientras el shell
ejecuta cualquiera de estos comandos (ver «Candados y shell apropiable»).

Los códigos de `zone halt` no cambian: inexistente 30, sin manifiesto 50,
no corre 45 (también el segundo `halt` seguido).

### Planificador apropiativo (SCHED)

Hasta SCHED los procesos de las zonas en segundo plano solo avanzaban
mientras el shell esperaba una tecla (`bg_step`/`bg_run`, que guardaban el
shell en `shell_ctx`); un comando largo del shell los dejaba quietos. Ahora,
con `bg_on`, cada tick del PIT pasa por `bg_tick` (`sched.lap`, desde
`irq_timer`), que reparte la CPU **por ronda (round-robin)** entre las
ranuras de proceso y el shell, en este orden:

```
ranura 0, ranura 1, ..., ranura 7, shell, ranura 0, ...
```

**Quantum.** `SCHED_Q = 2` ticks del PIT (20 ms a 100 Hz) para un proceso y
para el shell que trabaja. El shell que solo espera una tecla cede en el
primer tick, y una tecla que llega le devuelve la CPU en el tick siguiente
(no espera la vuelta). Un proceso con la cuota por ventana de su zona agotada
sale en el acto; si nadie más quiere la CPU, se la queda el shell, que espera
con `hlt` (tope duro, como la tarea ociosa).

**El shell es código de anillo 0, no un proceso.** Cuando el PIT lo saca,
su marco de interrupción (los 15 GPR que guarda el prólogo de `irq_timer` y
el marco de la CPU: rip, cs, rflags, rsp, ss, que en modo de 64 bits la CPU
empuja aunque interrumpa anillo 0) queda **en su propia pila** (la del shell,
`0xFFFFFFFF80090000` hacia abajo), y `shell_ksp` lo apunta. Mientras corre un
proceso nadie usa esa pila: una interrupción desde anillo 3 cae en el
TSS.rsp0 del proceso y una syscall en su pila de syscall. Se guarda también
el CR3 del shell (`shell_cr3`). Volver al shell es apuntar `frame` a
`shell_ksp + 120` (desde el PIT) o `resume_frame` (desde una syscall que
duerme o el último exit): `iretq` vuelve a anillo 0 con el rsp del shell.
Al entrar se cargan CR3 `0x1000`, TSS.rsp0 `0x86000` y la pila de syscall
`0x81000` del shell (`bg_leave`).

**Un proceso** guarda su marco completo en su pila de TSS.rsp0
(`proc_ksp`): los 15 GPR, rip, cs, rflags, rsp y ss de anillo 3. Al entrar se
cargan su CR3 (su PML4), su TSS.rsp0 y su pila de syscall (`bg_enter`,
`switch_to`). Los registros que vuelven a anillo 3 son los del propio marco
guardado; uno forjado (`forge`: el primero, el de una syscall que duerme)
los trae en 0 salvo rbp. No hay registros del kernel en ningún marco de un
proceso. Los `xmm` no se guardan: ni el kernel ni las syscalls los escriben
(Copihue no emite código `xmm` en `--flat`, y no hay asm propio que lo haga).

**Dónde se cambia de contexto (qué se protege y cómo).** El kernel no es
reentrante: el fs, el disco, la consola, el PMM, la red y las tablas de
procesos tienen estado global (búferes como `exec_buf`, `zone_raw`, el
cursor de la consola, los sockets). La regla:

- Un **proceso** se cambia solo cuando el PIT lo encuentra en **anillo 3**.
  Las syscalls corren con IF = 0 (SFMASK `0x200`), así que una syscall nunca
  queda a medias: las que esperan (`recv`, `accept`, `wait`) dejan un marco
  que vuelve a ejecutar el `syscall` y ceden la CPU (`udp_park`, `tcp_park`,
  `wait_park`), al otro proceso listo o, si no hay, al shell.
- El **shell** se cambia en **cualquier punto donde IF = 1**, también a mitad
  de un comando (SHELL-PREEMPT). Hasta SCHED solo dentro de una ventana
  (`shell_pre`: la espera de una tecla y `spin`), y fuera de ellas tenía un
  candado grande del kernel; ahora `shell_pre` ya no existe y lo que el shell
  puede tener a medias lo protegen candados finos (siguiente sección).

`zone halt` y `zone boot` sacan y meten procesos con IF = 0 (secciones
cortas), así que el PIT nunca ve una ranura a medio armar o a medio liberar.

**cputot y la cuota se cobran con el shell ocupado.** Con `bg_on`,
`zcpu_tick` y `udp_tick` corren en cada tick, corra quien corra: la ventana
de 20 ticks avanza con el tiempo, cada tick en que corre un proceso se le
cobra a su zona (y a `ps`, ticks por proceso), y `zm_cpu_reap` retira a una
zona que pasó `cputot` desde el tick del proceso o desde el del shell, con
todos los candados libres (SHELL-PREEMPT; si el shell tiene uno, el proceso
deja la CPU en ese tick y el retiro espera a que lo suelte). Una zona en
segundo plano queda `cpu-stopped` aunque el shell esté corriendo comandos.

**`spin <ticks>`** (1..6000) es el comando de diagnóstico: el shell gasta
CPU (`pause`) hasta que pasan n ticks del PIT (desde SHELL-PREEMPT ya no es
una ventana: el shell se saca igual que en cualquier comando), y dice

```
spin begin ticks=<n>
spin fin ticks=<n> shell=<ticks que corrió el shell> procs=<ticks que corrieron procesos> cambios=<cambios shell <-> proceso>
```

Un proceso que atiende rápido (httpd) corre entre dos ticks: no suma `procs`
pero sí `cambios`.

**`ps`** muestra la tabla y los contadores:

```
ps <ranura> pid=<pid> zona=<z> estado=<listo|corre|saliendo|duerme|zombi|wait|muere> ticks=<n>
ps switch timer=<proceso -> proceso por el PIT> shell=<shell <-> proceso> yield=<n> q=2 nproc=8
```

Sin zonas en segundo plano nada de esto corre: `zone boot` sin `bg`, `exec`,
`zone exec`, las cuotas por ventana y la tarea ociosa siguen con
`timer_should_switch` como antes (cambiar cada tick si hay otro listo),
ahora en ronda sobre las 8 ranuras.

#### Candados y shell apropiable (SHELL-PREEMPT)

Con zonas en segundo plano el PIT saca al shell en cualquier punto con
IF = 1, también a mitad de `ls`, `cat`, `fs write`, `zone list`, `ps` o una
lectura de disco: los procesos avanzan mientras el shell trabaja. Una sola CPU
y tres contextos de anillo 0: el shell (IF = 1, apropiable), una syscall (corre
entera con IF = 0; las que esperan vuelven a ejecutarse desde cero) y una IRQ
(IF = 0). Así, **un candado solo puede quedar tomado a través de un cambio de
contexto si lo tiene el shell**. `lock.lap`:

| Candado | Protege | Lo toma el shell | Lo toman las syscalls |
|---|---|---|---|
| `LK_FS` | fs, disco (blk/ATA/AHCI), `exec_buf` y la carga de programas, `fs_name`/`fs_path` | `fs ...`, `disk ...`, `zone boot`, `zone create` | 6, 7, 30, 32 |
| `LK_ZONE` | tablas de zonas y de procesos cuando el shell las recorre o cambia; `zone_raw/path/io` | `zone ...`, `ps` | 5, 6, 7, 8, 9, 25, 26, 27, 29, 30, 31, 32 |
| `LK_NET` (RED-04) | la tabla de sockets UDP y los TCB de TCP vistos por una syscall o por el shell, `net_on`, `net_gw` y los contadores de `net/udp/tcp stat` (no los anillos RX/TX: son de la IRQ) | `net ...`, `udp ...`, `tcp ...` (salvo `plant`, y desde RED-05 `net plant`: LK_FS), `zone halt`, `zone destroy` | 12, 13, 14, 15, 17, 18, 19, 20, 21, 22; desde RED-05 también 29 (fork suma referencias a los sockets) |
| `LK_CON` | la línea de la consola | por línea, en `putc`: del primer carácter al `'\n'`; la suelta al esperar una tecla | 1 (si vacía la línea), 2, 3, 5, 10, 11, 14, 23, 24, 26, 27, 29, 30, 32 |

Dueño (`lk_owner`): libre (0), shell (1) o la ranura i (2 + i) durante su
syscall; 0 solo quiere decir libre. Secciones cortas con IF = 0 para lo que
es muy corto o lo toca una IRQ: cada carácter de `putc`, cada marco del PMM
(`alloc_from`, `free_page`), cada sector ATA, armar y retirar un proceso
(`zone boot`, `zone halt`), los anillos RX/TX del e1000 y su búfer de envío (los
comparten la IRQ de la e1000, `net ping`, `net arp` y los envíos de las
syscalls; RED-04: la IRQ nunca toma `LK_NET` y entrega a los sockets con
IF = 0), `tcp_tick`/`udp_tick` desde el PIT, la contabilidad de los candados y el fin del
modo (`bg_check_end`).

- **Shell.** `run_command` toma los candados del comando (`cmd_locks`) antes
  de leer los argumentos a los búferes compartidos y los suelta al terminar.
  Es reentrante. Nunca espera: cuando el shell corre, ninguna syscall está a
  medias, así que todo candado está libre o ya es suyo (`viejos` cuenta si
  alguna vez no fue así). `sched_go` le quita los candados mientras corren
  procesos en primer plano.
- **Syscall.** `sys_user` llama a `lk_sys_enter` antes que nada. Si el shell
  tiene un candado que la syscall necesita, **no gira**: `lk_park` deja su
  marco listo para volver a ejecutar el `syscall` con sus argumentos (rax,
  rdi, rsi, rdx, r10, r8), su rbp y sus r12..r15 (los lee `save_context`; el
  cuerpo de una syscall no los toca), y le da la CPU al shell, el dueño. No
  vuelve a elegirse hasta que el shell lo suelte (`proc_lkw`, `bg_eligible`):
  sin espera activa. Si no, la syscall los tiene hasta volver, ceder la CPU
  (`switch_to`, `bg_leave`, `wait_park`, `sys_exec`) o morir
  (`release_proc`). Las esperas con `sti; hlt` en primer plano (recv, accept
  sin zonas en segundo plano) duermen sin candados.
- **Traspaso.** Si el shell suelta un candado que alguien espera, cede la CPU
  en el primer punto con IF = 1 (`lk_maybe_yield`: al final de
  `lk_shell_give` o de `putc`): sin eso, el comando siguiente lo volvía a
  tomar enseguida y el que esperaba solo entraba si el PIT caía justo en el
  hueco (httpd tardaba más de 8 s en contestar). `cede` lo cuenta; no cuenta
  como apropiación (`cmd`).
- **IRQ.** Ninguna toma un candado. El retiro por `cputot` y la muerte por
  un fallo de anillo 3 imprimen y tocan las tablas: se hacen solo con todos
  los candados libres (`lk_quiet`). Si no, quedan pendientes: el proceso del
  `cputot` deja la CPU en ese tick y ya no se elige (`zone_kpend`); el del
  fallo queda `muere` (estado 7, `user_doom`) y la CPU pasa al shell. Los
  retira `lk_reap` cuando el shell suelta su último candado, o el PIT en el
  primer tick sin candados, con las mismas líneas y el mismo código de salida.
- **Dueño muerto.** Lo que tenía una syscall que no vuelve (exit) lo suelta
  `release_proc` (`muertos`); una ranura retirada mientras esperaba deja de
  esperar (`esperas-muertas`). El shell no muere.
- **Orden (estricto, RED-04).** FS, ZONE, NET y CON, siempre en ese orden.
  `lk_shell_take` recorre los bits de un comando de menor a mayor (`zone
  boot`: FS y ZONE; `zone halt`: ZONE y NET). CON es siempre el último: va
  por línea, en `putc`, con todo lo demás ya tomado. El shell no puede tomar
  uno nuevo de menor rango que otro que ya tiene (CON aparte): `desorden`
  lo cuenta y tiene que quedar en 0. Solo `lock hold|run` anida a propósito
  fuera de orden (el comando que se le da corre con el candado ya tomado) y
  ahí no se cuenta. Una syscall los toma todos juntos al entrar. Además nadie
  espera teniendo un candado (el shell nunca espera, una syscall espera antes
  de tomar nada), así que el orden no puede cruzarse.
- **Esperas de red (RED-04).** Una syscall de red que duerme (recv, accept,
  connect, send con plazo) suelta `LK_NET` al ceder la CPU (`switch_to`,
  `bg_leave`) o al dormir con `sti; hlt` (`lk_sleep`/`lk_wake`), y lo vuelve
  a tomar al volver a ejecutar el `syscall` (`lk_sys_enter`; si el shell lo
  tiene, espera con `lk_park`). El shell que espera una respuesta (`net
  ping`, `net arp`) lo suelta entero antes de dormir y lo retoma al
  despertar (`lk_shell_pause`, `lk_shell_unpause`; `pausas` lo cuenta).
- **cputot, kill y `zone halt`** siguen andando con un proceso que espera un
  candado: el que espera no corre, y `release_proc` lo retira igual.

`lock` muestra el estado (antes de imprimir) y los contadores:

```
lock fs=<libre|shell|r<ranura>> zone=<...> net=<...> con=<...> parks fs=<n> zone=<n> net=<n> con=<n> muertos=<n> esperas-muertas=<n> viejos=<n> bug=<n> desorden=<n> pausas=<n> diferidos=<n> cmd=<n> cede=<n> espera=<n>
```

`parks`: syscalls que esperaron cada candado (en el orden de los candados).
`viejos`, `bug` y `desorden` tienen que quedar en 0 (un candado de una ranura con el shell corriendo; un give sin take
o una syscall que encuentra un candado del shell con el shell fuera de la
ronda; un candado tomado fuera de orden). `pausas`: esperas de red del shell
que soltaron `LK_NET`. `diferidos`: retiros que esperaron los candados. `cmd`: cambios de
contexto del PIT con el shell dentro de un comando (no esperando una tecla,
no en `spin`, no cediendo). `espera`: ranuras que esperan ahora.

Para probar los bordes: `lock hold <fs|zone|net> <ticks> [comando]` toma el
candado, gasta los ticks, informa y corre el comando con el candado tomado;
`lock run <fs|zone|net> <ticks> <comando>` corre el comando primero:

```
lock <hold|run> <c> ticks=<n> espera=<ranuras que lo esperan> pendientes=<retiros que esperan>
lock <hold|run> fin <c> parks=<syscalls que lo esperaron>
```

Errores, cada uno con su línea: `lock fail 1 candado-desconocido` (también
`con`, que solo va por línea), `lock fail 2 ticks` (fuera de 1..6000),
`lock fail 3 sin-comando` (`run` sin comando); otra palabra: `usage: ...`.

`rep <n> <comando>[;<comando>...]` (n de 1 a 10000) corre los comandos n
veces seguidas sin esperar teclas, cada uno con sus candados:

```
rep begin n=<n>
rep fin n=<n> ticks=<ticks del PIT> cambios=<cmd durante el rep> parks=<esperas de candados>
```

No se anida; uno vacío o fuera de rango da `usage: ...`; uno que no se
permite con zonas en segundo plano da `shell busy` y no corre ninguno.
`disk rd <lba> <1..256>` lee sectores del disco de datos con `LK_FS` y da
`disk rd lba=<l> n=<n> crc=<8 hex>` (o `disk rd fail <código del backend>`).

**Qué no se interrumpe y por qué**: lo que corre con IF = 0 (arriba) y las
syscalls. La espera de una tecla ya no es una ventana: el shell que espera
cede en el primer tick (`shell_idle`), como antes. Una línea de un proceso de
más de 128 bytes sale en dos vaciados del búfer de línea; si en medio no salió
nada más, el segundo sigue la misma línea (`uline_cont`).

#### Ranuras y pilas

`NPROC = 8` (`sched.lap`, configurable). Todas las tablas por ranura son
`[i64; NPROC]` (o `NPROC * k`: `proc_pages`, `proc_img`, `uline`,
`tcp_fdmap`). Las pilas de anillo 0 ya no están en la RAM baja
(`0x60000`/`0x68000` y `0x70000`/`0x78000`, que con sus guardas llenaban
`0x58000..0x90000`): están en la `.bss` de la imagen, en `kstk_area`
(`fork.lap`), alineada a 4096, que todas las tablas ven (la mitad alta
compartida, PD `0x5000`):

```
ranura i: base = kstk_area + i * 64 KiB
  base             guarda (sin hoja)
  base + 4 KiB     .. base + 32 KiB   pila de TSS.rsp0 (tope base + 32 KiB)
  base + 32 KiB    guarda (sin hoja)
  base + 36 KiB    .. base + 64 KiB   pila de syscall (tope base + 64 KiB)
```

`nx_split` deja sin hoja la página más baja de cada pila en la tabla de 4 KiB
de la imagen (`kguard_proc_va`): un desborde es `#PF` en la guarda, que no se
puede apilar y termina en `#DF` por IST1. `vm kguard` comprueba las 16
guardas (y las 8 de antes en la RAM baja, que siguen sin hoja aunque las pilas
de `0x58000..0x78000` ya no se usan) y lee la de la ranura 1: `guards=24`.
Cuesta 512 KiB de `.bss` (fin de imagen `0x5a961e`, tope `0x800000`).

Los pids de las ranuras que arma el shell siguen siendo ranura + 1 (1..8);
los de fork empiezan en 9 (`NPROC + 1`; antes en 3).

Las tablas de fds de UDP y TCP (`udp_fdmap`, `tcp_fdmap`, 4 fds por dueño)
tenían 4 dueños: las 2 ranuras y los dueños 2 y 3 de las autopruebas del
kernel (`udp test`, `tcp test`). Ahora son `NPROC + 2`: las 8 ranuras y
`UDP_K0`/`UDP_K1`, `TCP_K0`/`TCP_K1` (= 8 y 9) para las autopruebas.

### Prueba de SCHED

`tests/qemu_sched_test.sh` (en `make qemu-test`; sola con
`make qemu-sched-test`). QEMU propio con e1000 y slirp, `hostfwd` al 80 de
`10.0.2.16`:

| Sección | Qué exige |
|---|---|
| (a) httpd y `spin` | httpd en una zona en segundo plano; `spin 600`, y durante el spin `curl` recibe 200 con `sitio: zona-wa`; `spin fin` llega después del curl, con `cambios` > 0 |
| (b) dos CPU-bound | dos `gasta` (bucle en anillo 3 sin syscalls) en g1 y g2: los ticks de los dos en `ps` crecen entre dos `ps` con `spin 100` en medio; `switch timer` crece |
| (c) `cputot` | `gasta` con `cputot=400`: `zone cpu-stopped gt pid=1 ticks=400/400` sale entre `spin begin` y `spin fin` de `spin 1200`; `zone list` dice `cpu-stopped` |
| (d) tabla llena | `ptab` (hijos que salen y quedan zombis): fork -41 con 7 hijos (procs=8), -43 con 2 (procs=3); syscall 32 -1 desde una zona y -66 desde la global; `zone boot zq bg` 66, `zone boot zq` 67; `ps` con 8 procesos; `procs=9` 43 y `procs=0` 42; wait libera una ranura y fork vuelve a andar |
| (e) wait bloqueante | `wblk`: bordes -60, -65 (pid 0 y -5), -62, -63, -61 con WNOHANG, todos con rdx=-1; con el hijo dormido en recv y nadie más listo, `wait(-1)` duerme y despierta con el pid del hijo y 42 (en primer plano por la tarea ociosa); en segundo plano (con cuatro `gasta` en las ranuras 0..3: wblk y su hijo, con su socket UDP, en las 4 y 5) el shell contesta `ticks` mientras el padre duerme |
| (f) cierre | `zone bg fin mem=N antes=N`, sin `zone leak`, sin `user killed` ni excepciones |

Contra `171a717` falla (54 comprobaciones): `spin` da `shell busy`, `ps` no
existe, `gasta`/`ptab`/`wblk` no están en el disco y `procs=` es clave
desconocida.

### Prueba de SHELL-PREEMPT

`tests/qemu_shellpreempt_test.sh` (en `make qemu-test`; sola con
`make qemu-shellpreempt-test`). QEMU propio con e1000 y slirp, `hostfwd` al
80 de `10.0.2.16`. Programas nuevos (AXE2, `fork plant`): `fsw` (escribe y
relee archivos de su zona; modo en el archivo `modo`) y `falla` (muere por un
#PF de anillo 3 sin tocar el fs).

| Sección | Qué exige |
|---|---|
| (a) httpd y comandos reales | `rep 250` de `fs bigr`, `fs ls`, `fs cat`, `zone list`, `ps` y `disk rd` (no spin); 3 curl vuelven con 200 y `sitio: zona-wa` antes de `rep fin`, las respuestas salen entre `rep begin` y `rep fin`, `cambios` > 0; los 250 `fs big r` dicen ok, los `disk rd` dan un solo CRC; `lock` con `cmd` > 0 |
| (b) fs concurrente | dos `fsw` (300 rondas de escribir y releer 3 archivos) y el shell con `rep 150` de `fs write/cat/bigr`: `mal=0`, `f0..f2` y `fin0..fin2` byte a byte, los archivos del shell intactos, `fs scrub ok`; `parks fs` crece, `muertos` > 0, todo libre, `bug=0`, `viejos=0` |
| (c) regs | `lock run zone 150 zone boot rg bg`: el wait de `regs` espera el candado (`espera=1`) y se vuelve a ejecutar; rbx rsi r10 r8 r9 rdi en 0 (rdx salvo en wait) y wait da (-62, -1); r12/r13 sobreviven a la espera |
| (d) cputot | `gasta` con `cputot=300` queda `cpu-stopped` con `ticks=300/300` entre `rep begin` y `rep fin` |
| (e) bordes | cputot con `lock hold zone`: `pendientes=1`, retiro después de `fin` con `150/150`; `falla` con `lock run zone`: `pendientes=1`, `user killed ... vec=14` después de `fin`; `zone halt` con `fsw` esperando `LK_FS`: `espera=1`, `halted pag=0`, `esperas-muertas` crece; errores de `lock`, `rep` y `disk rd` con líneas distintas |
| (f) cierre | `zone bg fin mem=N antes=N`, candados libres, `bug=0`, `viejos=0`, sin excepciones del kernel; solo `falla` murió por un fallo |

Con `soloa` como segundo argumento corre solo (a) con comandos que ya se
permitían antes (`fs ls/cat/stat`, `zone list`, `ps`), para medir contra una
base a la que solo se le agregó `rep`.


### Prueba de ZONAS-IP

`tests/qemu_zoneip_test.sh` (en `make qemu-test`; solo ella con
`make qemu-zoneip-test`). QEMU propio con slirp y tres `hostfwd` al 80 de
`10.0.2.16`, `10.0.2.17` y `10.0.2.18`, y `filter-dump` para la captura.
Una comprobación que falla deja `FAIL` y la prueba sigue (así, contra el
código viejo, se ven todas); termina en 1 si hubo alguna.

| Sección | Qué exige |
|---|---|
| (a) códigos sin prueba | 58 (`/zonas/r58` es un archivo), 52 (`program` es un directorio), 53 (un archivo que no es AXE), 57 (`base=` con `/zonas/<nombre>` ya creado) |
| (b) `ip=` | los bordes de la tabla de arriba con su código (60, 61, 62); `10.0.2.16` y `10.0.2.17` aceptadas; la misma IP en otra zona 61; `zone list` con `ip=` |
| (c) sockets (`zred`) | zona con IP: bind 0, mismo puerto -98, `10.0.2.15` y `10.0.2.17` -99, su IP explícita 1, listen 80 0 y -98, `10.0.2.16:80` -99, connect al puerto 0 -22; zona sin IP: -101 en todo; zona con IP sin las syscalls de red: -1; red apagada: -100 |
| (d) dos httpd | `zone boot wa bg` y `zone boot wb bg`; `curl` a cada puerto: 200 con `sitio: zona-wa` y `sitio: zona-wb`; `10.0.2.18` no contesta; `/estado` en una zona 503 |
| (e) halt | con las dos en marcha: `zone boot zr` (sin bg) 67 (SCHED; antes 54, y `zone boot zr bg` también 54: con 8 ranuras ya no falla), `exec zred` shell busy, `zone boot wa xx` 63; `zone halt wa` (httpd en `accept`): halted, `pag=0`, wb sigue contestando y wa no; segundo halt 45; wa vuelve a arrancar y contesta; halt de wb y de wa seguidos: `zone bg fin mem=N antes=N` sin `zone leak`; después `zone boot` sin bg anda |
| (f) captura | `tcpdump`: ARP reply del invitado por `10.0.2.16` y `10.0.2.17` y no por `10.0.2.18`; TCP del 80 desde `10.0.2.16` y `10.0.2.17`, nada de `10.0.2.18` ni de `10.0.2.15:80` |

### Lo que queda fuera

- **Exclusive-IP de Solaris** (una interfaz por zona, con su propia MAC y su
  propia pila). Hay una sola e1000 y una sola pila: la «IP exclusiva» de
  ZONA-NET-01 (`zone ip`) es una IP propia de la zona sobre esa pila
  compartida, no una interfaz propia.
- **Aislamiento de red en zonas sin manifiesto sin `zone ip`.** `zone create
  <nombre> <páginas>` + `zone net` sigue compartiendo la IP de la global, por
  compatibilidad con las pruebas de UDP, TCP y HTTP. Desde ZONA-NET-01 `zone
  ip <nombre> <a.b.c.d>` le da una IP propia (ver «IP exclusiva con zone ip»).
- **Persistencia.** Desde ZONA-PERSIST-01 el manifiesto (cuota, máscara, IP,
  programa, autoboot) se guarda en `/etc/zonas` con `zone save`; ver
  «Persistencia de manifiestos». El estado y los contadores siguen en memoria.
- **Más de 8 procesos.** Hay `NPROC = 8` ranuras (SCHED). Subirlo es
  cambiar la constante: cada ranura cuesta 64 KiB de `.bss` de pilas.
  Mientras hay zonas en segundo plano el shell no arma otros procesos (`shell
  busy`).
- **Concurrencia dentro del kernel.** Desde SHELL-PREEMPT el shell se
  interrumpe en cualquier comando, con candados finos (arriba). Pero una
  syscall nunca se interrumpe para correr otra cosa (corre con IF = 0), los
  candados tienen granularidad de subsistema (un `fs ls` del shell hace
  esperar a toda syscall del fs) y de comando (el shell tiene `LK_FS` todo el
  comando, no solo durante cada llamada al fs). Una sola CPU: no hay candados
  de giro ni atómicos entre CPUs. Los comandos que cambian el fs entero
  (`fs format`, `rollback`, `migrate`), los de red que no son `stat`, y los
  que arman procesos en primer plano siguen fuera con zonas en segundo plano.
  Las otras esperas (`udp_park`, `tcp_park`, `wait_park`) siguen forjando el
  marco con r12..r15 en 0 (solo `lk_park` los conserva).
- **Prioridades.** La ronda es pareja: no hay prioridades ni quantum por zona
  (la cuota `cpu=` por ventana y `cputot` sí siguen).
- **FPU/SSE.** El cambio de contexto guarda los 15 GPR, no los `xmm`: los
  programas de Copihue `--flat` no los usan y el kernel no los escribe.
- **Máscara de red, rutas, más vecinos.** Todo sale hacia la MAC de la
  puerta; el kernel no sabe qué IP están en la red local.
- Un solo programa por manifiesto, que se lee de la raíz global (no de la
  raíz de la zona).
- El manifiesto se lee una vez en `zone create`; cambiar el archivo después
  no cambia la zona (hay que `destroy` y `create`).

## Persistencia de manifiestos (ZONA-PERSIST-01)

Una zona con manifiesto se puede guardar en el disco y vuelve sola en el
próximo arranque. El código está en `src/kernel/copihue/zpersist.lap`.

### Dónde

Cada manifiesto guardado es un archivo normal de FS v2 en
`/etc/zonas/<nombre>` (como `/etc/zones/` de Solaris). El formato del disco
no cambia: el archivo entra en `fs snap`, `fs rollback`, `fs scrub` y
`fs migrate` como cualquier otro, y el nombre (hasta 8) cabe de sobra en los
15 bytes de un nombre de FS v2.

`/etc/zonas` queda fuera de toda raíz de zona (`/zonas/<nombre>`). Una zona
no global no lo alcanza:

- syscalls 6 y 7 con `/etc/zonas/pz` o `../../etc/zonas`: -13 (negación de
  ruta, suma `niega`); con `etc/zonas/pz` la ruta cae dentro de su propia
  raíz y da -7;
- `base=` no puede ser `/etc`, `/etc/zonas` ni nada debajo: 77
  `base-protegida` (el clon le daría una copia de todos los manifiestos);
- los comandos `zone ...` son del shell, que es la zona global.

Una zona tampoco ve su propio manifiesto: ni leerlo ni cambiarlo.

### Formato (versión 1)

Texto, una clave por línea, **todas obligatorias (salvo `dquota`, y desde ZONA-NET-01 `ip`, `restart`, `max_restarts` y, desde ZONA-SVC-01, `service`) y en este orden**, sin
comentarios ni líneas vacías, y `\n` al final:

```
lzm=1
name=pz
program=zpget
mem=12
procs=2
cpu=10
cputot=5000
syscalls=1,5,6,7,8
ip=10.0.2.31
autoboot=1
crc=390a49de
```

| Clave | Valor |
|---|---|
| `lzm` | versión del formato; hoy solo `1` |
| `name` | 1 a 8 letras o dígitos; tiene que ser el nombre del archivo |
| `program` | AXE de la raíz global, 1 a 15 bytes, sin `/` |
| `mem` | tope de páginas, 1..4096 |
| `procs` | tope de procesos, 1..8 |
| `cpu` | ticks por ventana de 20, 1..20, o `-` (sin límite) |
| `cputot` | tope total de ticks, 1..100000, o `-` (sin tope) |
| `syscalls` | la máscara, con las reglas de `zone create`: ni 0, 2, 9, 10, 11, 23, 24, 27, 32 ni desde 33 (49) |
| `ip` | IP local (la exclusiva de la zona, la de `zone ip`), o `-` (sin red). ZONA-NET-01: la línea puede faltar (un manifiesto escrito a mano o de antes): la zona carga sin IP exclusiva. `zone save` la escribe siempre |
| `autoboot` | `0` o `1` |
| `dquota` | opcional (ZONA-QUOTA-01): cuota de bloques en disco, 1..1024. Se escribe solo si la zona tiene cuota; un manifiesto sin ella (también los de antes) carga sin cuota. Un valor malo (`abc`, `0`, `-`, `2000`) es 80 |
| `restart` | opcional (SMF-01), después de `dquota`: `on-failure` o `always`. Se escribe solo si la política no es `never`; sin la línea, `never`. Otro valor: 86 |
| `max_restarts` | opcional (SMF-01), después de `restart`: 0..64. Se escribe solo si no es 3; sin la línea, 3. Otro valor: 87 |
| `service` | opcional y repetible (ZONA-SVC-01), al final, después de `max_restarts`: los servicios 1..n-1 de la zona en orden, uno por línea, con las reglas de `program` (47). Se escriben solo si la zona tiene más de un servicio: uno de un solo programa queda byte a byte igual. Repetido (también el `program`): 93; más de 3: 92; fuera de lugar: 73 |
| `crc` | CRC-32 de blk.lap (el de gzip y Ethernet), 8 hex en minúsculas, de todos los bytes anteriores a esta línea |

No se guarda `base=`: solo sirve al crear la raíz, y la raíz ya está en
`/zonas/<nombre>`. La cuota de CPU que se guarda es la del manifiesto
(`cpu=`); un `zone cpu <nombre> <n>` es de la corrida y no se guarda.

El CRC detecta daño accidental. No protege contra quien escribe a propósito:
eso lo impide el aislamiento (solo la zona global escribe `/etc/zonas`), y aun
con un CRC bueno cada campo pasa por las mismas pruebas que en `zone create`:
un archivo armado a mano con `syscalls=...,23` da 49.

### Comandos

Solo desde el shell (zona global); se permiten con zonas en segundo plano.

| Comando | Qué hace | Salida |
|---|---|---|
| `zone save <nombre>` | escribe `/etc/zonas/<nombre>` (crea `/etc` y `/etc/zonas` si faltan) y lo relee con la lectura estricta | `zone save <n> ok autoboot=<0\|1> bytes=<n>` |
| `zone unsave <nombre>` | borra el archivo. La zona en memoria y su raíz no cambian. Sirve aunque la zona no esté cargada | `zone unsave <n> ok` |
| `zone load` | carga los manifiestos guardados cuyas zonas no están definidas. Uno malo no corta los demás y no crea nada | una línea por archivo y `zone load ok cargadas=<a> ya=<b> rechazadas=<c>` |
| `zone autoboot <nombre> on\|off` | cambia el flag y vuelve a guardar (la zona tiene que estar guardada: 68) | `zone autoboot <n> on ok` |
| `zone disk` | lee y valida cada archivo de `/etc/zonas`, sin cargar nada | `zone disk <archivo> ok autoboot=<a> definida\|sin-cargar`, o `... fail <n> <nombre>`, y `zone disk total=<n>` |
| `zone show <nombre>` | el manifiesto que `zone save` escribiría, en una línea (desde la memoria) | `zone show <n> name=... autoboot=<a>` |
| `zone pget` | escribe `zpget` (`src/user/zpget.lap`), el programa de la prueba | `zone pget plant ok` |

Por archivo, `zone load` imprime `zone load <archivo> loaded <ranura>
autoboot=<a>`, `zone load <archivo> skip ya-definida` (no lo lee) o `zone load
<archivo> fail <n> <nombre>`. Una zona cargada queda `defined`, con la raíz
`/zonas/<nombre>` que ya estaba (si falta, se crea vacía).

**`zone destroy` y `zone unsave` son independientes.** `zone destroy` libera
la ranura en memoria y deja el manifiesto guardado y la raíz: la zona vuelve
con el próximo `zone load` o arranque. Para quitarla del todo: `zone unsave`
y `zone destroy` (y `fs rm -r` dentro de la raíz si se quieren borrar los
archivos). `zone unsave` sola deja la zona corriendo hasta el reinicio.

### Al arrancar

Antes del primer prompt, si el disco de datos tiene un FS v2 válido con
`/etc/zonas`, el kernel hace lo mismo que `zone load` (líneas `zone autoload
...`) y arranca en segundo plano cada zona con `autoboot=1`: `zone autoboot
<nombre> bg` y las líneas de `zone boot <nombre> bg`. Si el programa no carga
(51, 52, 53, 55...), sale su `zone fail` y la zona queda `defined`. Sin disco,
sin FS v2, con un disco v1 o sin `/etc/zonas` no imprime nada y el arranque es
el de siempre: el backend de bloques queda sin elegir (el primer `blk`, `disk`
o `fs` elige como antes) y el sondeo no imprime las líneas `ahci dbg` de un
AHCI que falta. Para no demorar el prompt, el sondeo mira una vez el estado del
esclavo IDE (`ata_present`): sin esclavo (BIOS con un solo disco, q35) pasa
directo a AHCI en vez de esperar los 60 s del IDENTIFY.

### `fs rollback`

Los manifiestos son archivos: `fs snap s1`, `zone unsave qz` y `fs rollback
s1` devuelven `/etc/zonas/qz`. El rollback no toca las zonas en memoria; un
`zone load` carga lo que vuelve y no esté definido.

### Códigos

Cada hecho tiene su código (`zone fail <n> <nombre>`), sin centinelas
compartidos:

| n | nombre | cuándo |
|---|---|---|
| 68 | `manifiesto-no-guardado` | no hay `/etc/zonas/<nombre>` (`unsave`, `autoboot`) |
| 69 | `manifiesto-error-es` | el fs o el disco fallaron al leerlo (CRC de bloque, bloque malo) |
| 70 | `manifiesto-sin-cabecera` | no empieza con `lzm=<cifras>` |
| 71 | `manifiesto-version-desconocida` | `lzm=` distinto de 1 |
| 72 | `manifiesto-truncado` | sin `\n` final o sin línea `crc=` |
| 73 | `manifiesto-corrupto` | CRC que no calza, o línea `crc=` mal formada o que no es la última, o una clave fuera de orden, que sobra o que falta |
| 74 | `manifiesto-nombre-distinto` | `name=` no es el nombre del archivo |
| 75 | `manifiesto-no-es-archivo` | `/etc/zonas/<nombre>` es un directorio |
| 76 | `manifiesto-no-escrito` | el fs no pudo escribirlo o borrarlo (lleno, `/etc` que es archivo...) |
| 77 | `base-protegida` | `base=` en `/etc`, `/etc/zonas` o debajo |
| 78 | `sin-fs-v2` | sin disco de datos, sin superbloque v2 válido, o disco v1 |
| 79 | `autoboot-invalido` | `autoboot=` que no es `0` ni `1` |
| 80 | `dquota-invalida` | `dquota=` que no es un número de 1 a 1024 (ZONA-QUOTA-01). Una clave de más después de `autoboot` (o `dquota` dos veces) sigue siendo 73 |
| 86 | `politica-invalida` | `restart=` que no es `never`, `on-failure` ni `always` (SMF-01) |
| 87 | `max-restarts-invalido` | `max_restarts=` fuera de 0..64 (SMF-01). `restart` después de `max_restarts`, o una de las dos repetida, es 73 |

Los valores malos de un campo dan los códigos de siempre: 33 (más de 512
bytes o línea de más de 80), 37, 40, 42, 43, 47, 49, 60, 61, 62. 30 y 50
como en `zone boot`; 63 para `zone autoboot <n> <algo>`; 40 para `zone unsave`
con un nombre inválido; 46 sin ranuras.

### Prueba

`tests/qemu_zpersist_test.sh` (`make qemu-zpersist-test`, también en `make
qemu-test`): tres arranques de QEMU sobre el mismo disco de datos.

| Arranque | Qué mira |
|---|---|
| 1 | disco en cero: nada de `zone autoload`. Bordes 30, 50, 68, 40, 63. pz con todos los campos; `zone save` escribe exactamente el archivo esperado y su CRC es el de `gzip`; `autoboot on` lo reescribe; zpget en pz: -13, -13, -7, -13, -13, lee `f` y escribe `g` en su raíz. `base=` 77. Un archivo malo por código (E/S con `fs corrupt` 69, 70, 71, 72, 73, 74 y 49 con CRC bueno, 75, 79) en `zone disk` |
| 2 | el kernel carga pz y qz, rechaza los 10 malos con su código y sin zona, y arranca pz (autoboot=1) en segundo plano: zpget lee `f` del arranque 1. `zone show` igual que en el arranque 1, `zone list`, `zone ls`, la raíz. `zone load` con ya=2; `zone destroy qz` + `zone load` la recarga; `fs snap` + `zone unsave` + `fs rollback`; `autoboot off`; `fs scrub ok` |
| 3 | pz y qz cargadas con autoboot=0: ninguna arranca |

### Lo que queda fuera

- El estado (`running`, `exited`...), los contadores y la cuota de `zone cpu`
  no se guardan: una zona cargada empieza `defined`.
- Las zonas sin manifiesto (`zone create <nombre> <páginas>`) no se guardan
  (50).
- El CRC no autentica: no hay firma. Lo que protege es que solo la zona
  global escribe `/etc/zonas`.
- Un cambio al archivo no cambia una zona ya definida: hay que `zone destroy`
  y `zone load`.

## Cuota de disco (ZONA-QUOTA-01)

Cada zona puede tener un tope de **bloques en disco** para su árbol
`/zonas/<nombre>`, como `zfs set quota`. `0` es sin tope (lo que traen todas
las zonas al nacer). La cuota vive en la tabla de zonas (`zone_dquota`,
`zone.lap`) y viaja en el manifiesto (`dquota=`).

### Comando

Solo desde el shell (la zona global); fuera de ella, `zone denied` como todo
`zone`. Se permite con zonas en segundo plano.

| Comando | Salida |
|---|---|
| `zone dquota <nombre> <bloques>` (0..1024; 0 = sin tope) | `zone dquota <n> <bloques> ok` |
| `zone dquota <nombre>` (lee el disco) | `zone dquota <n> usados=<u> cuota=<bloques o ->` |

Errores: 30 `zona-inexistente`, 50 `zona-sin-manifiesto` para la global (no
tiene cuota, como en `zone save global`), 80 `dquota-invalida` (sin cifras,
`-1`, más de 1024, o algo más después del número) y 58 `raiz-error-fs` si no
se pudo contar la raíz. Sirve también para las zonas sin manifiesto (`zone
create <nombre> <páginas>`), pero esas no se guardan.

La cuota es de la zona en memoria: `zone save` la escribe en
`/etc/zonas/<nombre>` y al arrancar vuelve con el manifiesto. Un manifiesto
sin `dquota=` (los de antes de ZONA-QUOTA-01) carga sin cuota, y una zona sin
cuota se guarda byte a byte como antes (sin la línea).

Se ve en:

- `zone ls`: ` dquota=<bloques>` al final de la línea, solo si hay cuota;
- `fs stat`: `fs stat zona <nombre> bloques=<usados> cuota=<bloques>` (el
  `cuota=` solo si la zona viva de ese nombre tiene cuota);
- `zone show` y el manifiesto guardado: `dquota=<bloques>`.

### Qué cuenta y cuándo se niega

El uso es lo mismo que `fs stat zona`: los bloques alcanzables desde
`/zonas/<nombre>` en el árbol vivo, con el inodo del directorio (una raíz
vacía usa 1). Los snapshots no cuentan. Una zona clonada con `base=` cuenta
también los bloques que comparte con su base.

Se aplica en la **syscall 6** de una zona no global, antes de asignar un solo
bloque: el kernel calcula cuánto crecería el árbol (inodo y datos del archivo
nuevo, menos los del archivo que reemplaza, más un bloque si el directorio
necesita otro para la entrada nueva) y, si `usados + crecimiento > cuota`:

- devuelve **-122 `ZONE_E_DQUOTA`**, que ningún otro hecho usa (-42 es la
  cuota de páginas, -13 una ruta negada, -7 un archivo o directorio que no
  existe, y los errores del disco o de E/S son los códigos de fs con signo
  menos, como -5 o -8);
- suma `niega` de la zona y deja `zone-deny` (sonda 19) con `a` = 6 (la
  syscall) y **`b` = 6** (cuota de disco);
- no toca el disco: el archivo de antes queda igual, no se asigna ningún
  bloque y `fs scrub` sigue limpio.

Una escritura que no hace crecer el árbol (reescribir un archivo con el mismo
tamaño o menos) pasa siempre, aunque la zona ya esté sobre la cuota (por
ejemplo, si se bajó después): así la zona puede achicarse. La zona global
(el shell, `fs write`, `zone rm`) no está sujeta a la cuota: es la que
administra.

### Prueba

`tests/qemu_zquota_test.sh` (`make qemu-zquota-test`, también en `make
qemu-test`), dos arranques sobre el mismo disco. El programa de la zona es
`fsw` en modo `q` (`src/user/fsw.lap`): `modo` = `q<s><nombre>` escribe
`<nombre>` con 48 bytes y lo relee.

| Arranque | Qué mira |
|---|---|
| 1 | bordes 30, 50 y 80; cuota 6 con 4 usados: `a` entra justo (6/6), `b` da -122 con `niega=1` y un `zone-deny` `a 6 b 6`, `b` no existe, `a` intacto, `fs scrub ok` y `fs stat` sin cambios; reescribir `a` pasa; `zone save` escribe `dquota=6`; manifiestos guardados sin `dquota` (cargan), con `abc`, `0`, `-`, `2000` (80), clave extra o repetida (73); `zone create` con `dquota=4` y `dquota=x` (80) |
| 2 | zq vuelve con `dquota=6` (`zone ls`, `zone dquota`, `fs stat`, `zone show`) y `b` sigue negada; cuota 8: `b` pasa y se lee; cuota 0: `c` pasa; `zone save` sin cuota es el formato de antes |

## Supervisión y reinicio (SMF-01)

Una zona con manifiesto puede reiniciarse sola cuando su programa termina, al
estilo de un servicio de Solaris SMF (`svc.startd`): una **política de
reinicio**, un tope de reinicios seguidos y un estado **`maintenance`** del
que solo se sale con `zone clear` (como `svcadm clear`). Las zonas sin
manifiesto y la global no se supervisan.

### Política

| Política | Se reinicia cuando el último proceso de la zona se va... |
|---|---|
| `never` (por defecto) | nunca: la zona queda `exited`, como siempre |
| `on-failure` | con `exit(n)` de `n` ≠ 0, o muerto por un fallo de anillo 3 (`last_exit` 256 + vector, p. ej. 270 por un #PF). Con `exit(0)` queda `exited` |
| `always` | siempre, también tras `exit(0)` |

Cada zona lleva, en la tabla de zonas (`zone.lap`):

- `max_restarts` (`zone_rmax`): 0..64, 3 por defecto;
- `restarts` (`zone_rcnt`): reinicios automáticos seguidos. Vuelve a 0 con
  un `zone boot` manual, con `zone clear` y al crear o cargar la zona; un
  reinicio automático no lo pone en 0;
- `last_exit` (`zone_lastx`): el código del último proceso que se fue: el
  `exit` (0..255), 256 + vector si murió por un fallo, 300 si lo retiró el
  tope `cputot`, 301 si lo retiró `zone halt` y 302 si se fue sin exit ni
  fallo (`proc_kill` desde la global); `-` si nunca corrió. `release_proc`
  (`sched.lap`) lo deja en `zone_rel_code` antes de `zone_release`;
- la marca de `zone halt` manual (`zone_hreq`) y la de reinicio pendiente
  (`zone_rpend`).

Cuando se va el último proceso de una zona `running` (`zm_last_gone`,
`zman.lap`), y la política pide reinicio: si `restarts < max_restarts`, suma
1 a `restarts`, la zona pasa a `exited` y queda un reinicio pendiente; si no,
pasa a **`maintenance`** (estado 6, `ZS_MAINT`) y no se reinicia más. Así una
zona nunca se reinicia más de `max_restarts` veces seguidas: con on-failure 2
y un programa que siempre falla corre 3 veces y queda en `maintenance`. Con
`max_restarts=0` la primera falla ya es `maintenance`.

**`zone halt` nunca reinicia**, sea cual sea la política: marca la detención
como manual y la zona queda `halted`. Una zona `exited` con un reinicio
pendiente también acepta `zone halt` (cancela el reinicio). Una zona
`cpu-stopped` tampoco se reinicia: el tope `cputot` es administrativo y un
reinicio lo saltaría.

### Dónde se reinicia

`zm_last_gone` corre con IF en 0 (la syscall `exit`, la IRQ del PIT, el
retiro de un proceso muerto): solo anota. El reinicio se hace después, desde
un punto seguro, sin IRQ, sin candados tomados, sin recursión y sin tocar el
planificador desde adentro:

- **`zone boot <nombre>` (primer plano):** al volver `sched_go`, el mismo
  comando vuelve a armar y correr la zona (`zm_fg_run`) mientras quede un
  reinicio pendiente, cada vez con su `zone restart` y su `zone boot end`.
- **Segundo plano (`zone boot <nombre> bg`, `autoboot`, syscall 32):** el
  shell, cuando espera una tecla (`kbd_getc`, `keyboard.lap`), llama a
  `zm_restart_poll`, que toma `LK_FS` y `LK_ZONE` como un comando y arranca
  cada zona pendiente en segundo plano (`zm_boot_bg_r`). El PIT despierta al
  shell aunque nadie teclee, así que el reinicio no espera al usuario. Si el
  shell está dentro de un comando, espera a que termine.

Antes de cada reinicio sale

```
zone restart <nombre> <restarts>/<max> last_exit=<código>
```

y después las líneas de siempre de `zone boot`. Si el programa ya no se puede
armar (51, 52, 53, 54, 55, 66), la zona pasa directo a `maintenance`:
`zone restart <nombre> fail <n> <nombre del código> estado=maintenance`.

Cada cambio de estado deja `zone-state` (sonda 20, `zm_set_st`): una zona con
on-failure 2 que siempre falla deja `1>2 2>3 3>2 2>3 3>2 2>6`.

### Comandos

Solo desde el shell (la zona global; fuera de ella, `zone denied` como todo
`zone`). Se permiten con zonas en segundo plano.

| Comando | Salida |
|---|---|
| `zone policy <nombre> never\|on-failure\|always [max]` | `zone policy <n> <política> max=<m> ok` (sin `max`, queda el que había) |
| `zone policy <nombre>` | `zone policy <n> restart=<p> restarts=<r>/<m>` |
| `zone clear <nombre>` | `zone clear <n> ok estado=defined restarts=0` |
| `zone stat <nombre>` | `zone stat <n> estado=<e> restart=<p> restarts=<r>/<m> last_exit=<c\|-> halt=<0\|1> pend=<0\|1> proc=<vivos>` |

`zone clear` saca una zona de `maintenance`: `restarts` vuelve a 0 y la zona
queda `defined`, lista para `zone boot` (no la arranca). Cambiar la política
no toca ni el contador ni el estado.

Errores, uno por hecho: 30 `zona-inexistente`, 50 `zona-sin-manifiesto` (la
global o una zona sin manifiesto), 86 `politica-invalida`, 87
`max-restarts-invalido` (fuera de 0..64, sin cifras, `-1`, o algo más
después), 88 `zona-en-mantenimiento` (`zone boot` o la syscall 32 sobre una
zona en `maintenance`) y 89 `zona-no-en-mantenimiento` (`zone clear` de una
zona que no lo está).

Se ve en:

- `zone ls`: ` restart=<p> restarts=<r>/<m>` después de `tot=` (antes de
  `dquota=`), en toda zona con manifiesto;
- `zone list`: `estado=maintenance`, y ` restart=<p> restarts=<r>/<m>` al
  final solo si la política no es `never`, hubo reinicios o la zona está en
  `maintenance` (una zona sin supervisión sigue con la línea de antes);
- `zone stat` y `zone policy`.

### Persistencia

`zone save` escribe `restart=<p>` (si no es `never`) y `max_restarts=<m>` (si
no es 3) después de `autoboot` y `dquota`, dentro del CRC. Un manifiesto sin
esas líneas, como todos los de antes de SMF-01, carga con `never` y 3, y una
zona sin supervisión se guarda byte a byte como antes. Las mismas claves
sirven en el manifiesto de `zone create`. `restarts`, `last_exit` y el estado
no se guardan: una zona cargada empieza `defined` con `restarts=0`.

### Prueba

`tests/qemu_smf01_test.sh` (`make qemu-smf01-test`, también en `make
qemu-test`), dos arranques sobre el mismo disco, sin programas nuevos: falla
(#PF de anillo 3, `last_exit=270`), hola y zpget (`exit(0)`) y gasta (no
termina).

| Arranque | Qué mira |
|---|---|
| 1 | bordes 30, 50, 86, 87 (65, `x`, `-1`, de más), 89; f (falla) con on-failure 2: `zone boot f` corre 3 veces y queda `maintenance` con `restarts=2/2` y `last_exit=270` (`zone stat`, `zone ls`, `zone list`) y `zone-state` `0>1 1>2 2>3 3>2 2>3 3>2 2>6`; `zone boot f` (y `bg`) da 88; `zone clear f` la deja `defined` con `restarts=0`, otro `zone clear f` da 89; b (falla) con on-failure 1 en segundo plano se reinicia sola sin teclear nada y queda en `maintenance`, sin fuga; p (zpget) y h (hola) con on-failure no se reinician (`last_exit=0`); g (gasta) con always 5 en segundo plano: `zone halt g` la deja `halted` (`halt=1`, `last_exit=301`) sin reinicio (`zone-state` `0>1 1>2 2>4`); `zone save` escribe `restart=on-failure` y `max_restarts=2`; a mano: sin las claves carga, `restart=sometimes` 86, `max_restarts=99` 87, fuera de orden 73 |
| 2 | p y f vuelven con on-failure y max 2 (`zone policy`, `zone show`), old (sin claves) con never 3; `zone boot f` vuelve a dar 2 reinicios y `maintenance` |

### Lo que queda fuera

- No hay dependencias entre zonas, ni métodos de arranque o parada propios,
  ni espera entre reinicios: el reinicio es inmediato (en el próximo punto
  seguro).
- `restarts` cuenta reinicios seguidos desde el último arranque manual o
  `zone clear`; no se olvida con el tiempo (una zona que corre horas y falla
  sigue sumando).
- Una zona con varios procesos se evalúa con el código del último que se va.
  Con varios servicios (ZONA-SVC-01) es igual: la zona sigue `running`
  mientras le quede un proceso, y la decisión se toma con el código del
  último que se va.

## Varios servicios por zona (ZONA-SVC-01)

Una zona con manifiesto puede correr **hasta 4 programas** a la vez
(`ZONE_MAX_SVC`), sus *servicios*, todos dentro de la misma zona: la misma
raíz, la misma máscara de syscalls, las mismas cuotas (`mem=`, `procs=`,
`cpu=`, `cputot=`, `dquota=`) y la misma IP exclusiva (`ip=`). El servicio 0
es el `program=` de siempre; los demás se declaran con `service=` o con `zone
svc add`. Una zona de un solo programa no cambia en nada: ni sus salidas ni
su manifiesto guardado, byte a byte.

### Declarar servicios

En el manifiesto de `zone create`, `service=<programa>` es la única clave
**repetible**: cada línea agrega un servicio, en el orden en que aparecen
(después del `program=`, venga antes o después en el archivo). El nombre sigue
las reglas de `program=` (1 a 15 bytes de 33..126, sin `/`).

```
name=m
program=gasta
service=gastb
mem=32
procs=3
```

| Error | Código |
|---|---|
| nombre vacío, largo, con `/` u otro byte | 47 `programa-invalido` |
| un `service=` igual al `program=` o a otro `service=` | 93 `servicio-duplicado` |
| un cuarto `service=` (5 programas) | 92 `servicios-llenos` |

### Comandos

Solo desde el shell (la zona global; fuera de ella, `zone denied` como todo
`zone`). Se permiten con zonas en segundo plano (`LK_ZONE`). La lista es la de
la zona en memoria: `zone save` la guarda.

| Comando | Salida |
|---|---|
| `zone svc add <zona> <prog>` | `zone svc add <zona> <prog> ok total=<n>` (al final de la lista) |
| `zone svc del <zona> <prog>` | `zone svc del <zona> <prog> ok total=<n>` (los siguientes se corren; si se quita el 0, el 1 pasa a ser el `program=`) |
| `zone svc list <zona>` | una línea `zone svc <zona> <k> <prog> pid=<pid\|-> estado=<running\|stopped>` por servicio y al final `zone svc <zona> total=<n>/4 vivos=<m>` |

`pid` es el del proceso del servicio en el último arranque, si sigue vivo
(listo, corriendo, dormido o esperando un hijo; un zombi ya no); si no, `-` y
`stopped`.

Errores, uno por hecho (regla `sshhole`), en este orden:

| Código | Cuándo |
|---|---|
| 97 `svc-subcomando-invalido` | subcomando que no es `add`, `del` ni `list`, o palabras de más |
| 30 `zona-inexistente` | sin nombre, o la zona no existe |
| 90 `servicios-de-la-global` | la zona es la global |
| 50 `zona-sin-manifiesto` | zona de `zone create <nombre> <páginas>` |
| 91 `servicios-en-marcha` | `add` o `del` con la zona `running`, o con procesos vivos o zombis: la lista no se cambia en caliente |
| 47 `programa-invalido` | falta el programa, o no cumple las reglas de `program=` |
| 93 `servicio-duplicado` | `add` de un programa que ya es servicio de la zona |
| 92 `servicios-llenos` | `add` con 4 servicios |
| 94 `servicio-inexistente` | `del` de un programa que no es servicio de la zona |
| 95 `servicio-unico` | `del` del único servicio: una zona con manifiesto nunca queda sin programa |

`zone stat <zona>` agrega ` svcs=<n> vivos=<m>` al final, y `zone show`
(`zone save`) las líneas `service=`, **solo si la zona tiene más de un
servicio**; con uno, las dos líneas son las de antes.

### Arranque y alto

`zone boot` (primer plano o `bg`), `autoboot`, la syscall 32 (op 1) y el
reinicio automático de SMF-01 arrancan **todos** los servicios
(`zm_svc_build`, `zman.lap`): cada uno en una ranura de proceso (pid = ranura
+ 1), en orden; en primer plano el servicio 0 en la ranura 0, donde empieza
`sched_go`. Los programas se leen y se arman uno por uno (`exec_build` copia
la imagen a las páginas del proceso). Con zonas en segundo plano o
desde la syscall 32 todo pasa con IF en 0: ningún servicio corre antes de que
estén todos armados. Con más de un servicio, el arranque dice

```
zone boot bg <zona> pid=<p0> svcs=<n> pids=<p0>,<p1>,...
zone boot <zona> svcs=<n> pids=<p0>,<p1>,...      (primer plano)
```

Si no se pueden armar todos, se retiran los que ya estaban (páginas, tablas y
cupo de la zona vuelven: sin fugas de procesos ni de marcos), la zona queda
como estaba (estado y `last_exit`) y sale el código: 96
`servicios-sobre-procs` si la zona declara más servicios que su `procs=` (se
mira antes de armar nada; -96 en la syscall 32), 66 `tabla-llena` si no hay
ranuras de proceso para todos, 51/52/53 si un programa no existe, no se lee o
no es un AXE, y 54/55 si no cabe en el tope de procesos o de páginas de la
zona. Las cuotas son de la zona, no de cada servicio: `cputot=` cuenta los
ticks de todos y, al llegar, retira a todos (`cpu-stopped`).

La zona sigue `running` mientras le quede algún proceso; cuando se va el
último se evalúa su fin y, si su política lo pide, el reinicio (SMF-01), que
vuelve a lanzar todos los servicios. `zone halt` retira todos los procesos de
la zona (como siempre: sus páginas, tablas, cupo y sockets).

### Persistencia

`zone save` escribe los servicios 1..n-1 como líneas `service=<prog>`, en
orden, al final (después de `max_restarts`) y dentro del CRC, **solo si hay
más de uno**. `zp_parse` los lee estrictamente: cada valor con las reglas de
`program=` (47), sin repetir (93), a lo más 3 (92), y cualquier otra línea
después, o un `service=` antes de `max_restarts`, es 73. Una zona cargada
arranca, también por `autoboot`, con todos sus servicios.

### Prueba

`tests/qemu_zonasvc01_test.sh` (`make qemu-zonasvc01-test`, también en `make
qemu-test`), dos arranques de QEMU sobre el mismo disco, sin programas nuevos:
gasta (no termina), hola y zpget (`exit(0)`), falla (#PF de anillo 3) y dos
copias hechas con `fs cp` (gastb, fallb).

| Arranque | Qué mira |
|---|---|
| 1 | u (solo `program=hola`): `zone svc list`, `zone boot`, `zone stat` y `zone show` como antes y `/etc/zonas/u` byte a byte con su CRC; manifiestos de `zone create` con `service=` repetido o igual al `program=` (93), con `/` o vacío (47) y con cuatro (92); `zone svc add/list/del`; los códigos 30, 90, 50, 93, 92, 94, 95, 47, 97 y, en marcha, 91; m (gasta + gastb) en segundo plano: los dos en `ps` con la zona de m, `running` en `zone svc list`, `proc=2 svcs=2 vivos=2` en `zone stat`, `proc=2/3` en `zone ls`; `zone halt m` los retira sin fuga (`zone bg fin`, `fork free` igual); `cputot=40` retira a los dos servicios de c; `procs=1` da 96, un segundo programa inexistente 51 y un `mem=` que alcanza para uno solo 55, sin procesos ni marcos; r (hola + zpget) en primer plano corre los dos; f2 (falla + fallb, on-failure 1) se reinicia una vez relanzando los dos y queda en `maintenance`; `zone save m` escribe `service=gastb` (byte a byte); a mano: repetido 93, cuatro 92, `/` 47, fuera de orden 73 |
| 2 | `zone autoload ok cargadas=3 ya=0 rechazadas=4`; m (autoboot) arranca sola con sus dos servicios (`svcs=2 pids=1,2`, `zone svc list`, `ps`, `zone stat`, `zone show` con `service=gastb`); u igual que antes; sg (escrito a mano) corre sus dos servicios; `zone halt m` sin fuga |

Contra una imagen de la base (`ac40323`) falla en el primer `zone svc` (`zone
fail 11`: el subcomando no existe).

### Lo que queda fuera

- El mismo programa no puede ser dos servicios de una zona: para dos copias,
  dos nombres (`fs cp`).
- No hay orden ni dependencias de arranque entre servicios, ni reinicio de un
  servicio solo: la política de SMF-01 es de la zona entera (un servicio que
  termina no se relanza mientras otros sigan vivos).
- `zone list` y `zone ls` no muestran los servicios (`zone svc list`, `zone
  stat` y `zone show` sí).
