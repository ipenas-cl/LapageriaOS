# Sistema de archivos

Lapageria rosea es el nombre científico del copihue; antes AtomicOS.

Copy-on-write chico sobre `blk_read` / `blk_write`, con directorios
jerárquicos, archivos de hasta 72 KiB, snapshots, rollback y `fs scrub`.
El checksum del bloque sigue siendo el del sector de metadatos
([disco.md](disco.md)). Si no calza, la lectura devuelve error y el
shell no imprime esos bytes.

Los bloques 0 y 1 los usa el comando `disk` (el 0 es la prueba de CRC,
el LBA 2 es el sector de datos del bloque 1). El sistema de archivos
parte en el bloque 2.

**Versión 2.** El superbloque dice versión 2. Un disco con versión 1
(el directorio plano de 7 archivos) se rechaza: el shell imprime
`fs old version` y no toca nada. `fs migrate` lo pasa a versión 2 sin
perder nada (ver [Migración v1 a v2](#migración-v1-a-v2)); `fs format` lo
reescribe vacío.

## Superbloque

Hay dos copias, en los bloques 2 y 3. Cada operación escribe la copia
que no está publicada y le sube la generación. La copia viva queda
quieta hasta que la nueva cierra el CRC. Al montar se leen las dos y
gana la generación mayor cuyo magic, versión 2 y CRC calzan. Si la copia
nueva quedó a medias, sigue valiendo la anterior.

`fs_format` deja la generación 1 en el bloque 2 y la generación 0 en
el bloque 3, con el mismo árbol (la raíz vacía en el bloque 4). Así un
disco que ya tenía datos no esconde el formato nuevo.

| Offset | Bytes | Contenido |
|---|---|---|
| 0 | 4 | magic `AFS1` (`41 46 53 31`) |
| 4 | 4 | versión 2 |
| 8 | 4 | generación |
| 12 | 4 | raíz: bloque del inodo del directorio raíz vivo |
| 16 | 4 | cantidad de bloques del disco (tope 1024) |
| 20 | 4 | primer bloque asignable (4) |
| 24 | 4 | cantidad de snapshots |
| 28 | 4 | reservado |
| 32 | 128 | bitmap. El bit 1 significa ocupado. Bit `n` en el byte `32 + n/8` |
| 160 | 192 | 8 snapshots de 24 bytes |

Snapshot (desde el offset 160):

| Offset | Bytes | Contenido |
|---|---|---|
| 0 | 12 | nombre, con cero al final |
| 12 | 4 | bloque del inodo de la raíz de ese momento |
| 16 | 4 | generación al momento del snapshot |
| 20 | 4 | cero |

## Inodo

Un archivo y un directorio son un bloque inodo (84 bytes útiles, el
resto en cero) que apunta a sus bloques de datos. Magic `AINO`
(`41 49 4E 4F`).

| Offset | Bytes | Contenido |
|---|---|---|
| 0 | 4 | magic `AINO` |
| 4 | 4 | tipo: 1 archivo, 2 directorio |
| 8 | 4 | tamaño en bytes (en un directorio, 32 por entrada) |
| 12 | 4 | cantidad de bloques de datos |
| 16 | 64 | 16 bloques directos |
| 80 | 4 | bloque indirecto (0 si no hace falta) |

El bloque indirecto es un arreglo de 128 números de bloque (`u32`) y
se usa a partir del bloque 17. Un archivo llega a 16 + 128 = 144
bloques = **73728 bytes (72 KiB)**; escribir más da el código 9. Un
archivo de 64 KiB usa 128 bloques de datos, el indirecto y el inodo.
El bloque de datos es el contenido, sin cabecera: el CRC cubre los
bytes del archivo.

`fs_layout` exige `sizeof(FsIno) == 84`, `kind` en 4, `size` en 8,
`nblocks` en 12, `direct` en 16 e `indirect` en 80.

## Directorio

Un directorio es un inodo de tipo 2 cuyos bloques de datos guardan
entradas de 32 bytes, 16 por bloque, en el orden en que se crearon:

| Offset | Bytes | Contenido |
|---|---|---|
| 0 | 16 | nombre, con cero al final (hasta 15 bytes) |
| 16 | 4 | tipo: 1 archivo, 2 directorio |
| 20 | 4 | bloque del inodo |
| 24 | 4 | tamaño (el del hijo; se actualiza al subir) |
| 28 | 4 | cero |

Un directorio guarda hasta **64 entradas** (4 bloques, todos directos),
más que las 30 que se piden; la 65 da el código 6. Cada
directorio ocupa `ceil(32 * n / 512)` bloques: con 30 archivos son dos.
Un nombre mide 1 a 15 bytes imprimibles (33..126), sin `/`, y no puede
ser `.` ni `..`.

Una **ruta** son nombres separados por `/`, con la barra inicial
opcional y hasta 63 bytes; la profundidad máxima es 8. `/` es la raíz.
Un componente vacío (`a//b`) o un `..` es el código 11.

## Copy-on-write

Escribir reserva bloques libres, los llena y arma un inodo nuevo para
el archivo. Después sube: reescribe el directorio que lo contiene (bloques
de datos e inodo nuevos, con la entrada apuntando al inodo nuevo), luego
el directorio de ese, y así hasta la raíz. Cambiar `/a/b/c/f` escribe
cuatro directorios nuevos y el archivo. Recién al final se publica la
raíz nueva en el otro superbloque.

Qué se libera lo decide un barrido de alcanzabilidad (`fs_gc`) justo
antes de publicar: recorre desde la raíz nueva y desde cada snapshot,
marca todo lo que encuentra, y pone en cero el bit de lo ocupado que no
marcó. Un bloque que todavía cuelga de la raíz viva o de algún snapshot
sigue con el bit puesto y no se vuelve a entregar. Un subárbol que
comparten dos raíces se recorre una sola vez. Si el barrido encuentra un
bloque malo (CRC, inodo roto) no libera nada: es preferible filtrar
espacio que liberar algo que alguien usa.

La única escritura en un bloque ya publicado es la copia vieja del
superbloque, y solo cuando ya hay una copia más nueva.

## Llamadas

| Función | Qué hace |
|---|---|
| `fs_format` | bitmap, raíz vacía, las dos copias del superbloque |
| `fs_create(ruta)` | archivo de tamaño 0 |
| `fs_mkdir(ruta)` | directorio vacío |
| `fs_write(ruta, buf, len)` | reemplaza el contenido; si no existe, lo crea |
| `fs_read(ruta, buf, max)` | bytes leídos, o un código negativo |
| `fs_remove(ruta)` | saca un archivo o un directorio vacío |
| `fs_list(ruta)` | imprime `fs file <nombre>` o `fs dir <nombre>` |
| `fs_stat(ruta)` | imprime tipo, tamaño, bloques, inodo y primer bloque de datos |
| `fs_snapshot(name)` | guarda la raíz actual |
| `fs_read_snap(snap, ruta, buf, max)` | lee esa raíz, no la viva |
| `fs_rollback(snap)` | la raíz viva pasa a ser la del snapshot |
| `fs_snap_remove(snap)` | saca el snapshot y libera lo que solo él mantenía |
| `fs_diff(a, b)` | imprime las diferencias entre dos raíces (snapshot o `live`; ver [Diff](#diff-fs-diff)) |
| `fs_usage()` | imprime el uso del disco (`fs stat` sin ruta; ver [Uso](#uso-fs-stat-sin-ruta)) |
| `fs_remove_tree(ruta)` | saca un archivo o un directorio con todo lo de abajo |
| `fs_cp(origen, destino)` | FS-04: copia un archivo (bloques nuevos, un commit); reemplaza un destino archivo. Ver [Copiar y mover](#copiar-y-mover-fs-04) |
| `fs_mv(origen, destino)` | FS-04: mueve o renombra un archivo o un directorio en un solo commit, sin copiar datos |
| `fs_climb()` | la mitad de `fs_publish`: reescribe la cadena de directorios hasta una raíz nueva en memoria, sin `fs_gc` ni commit |
| `fs_clone_dir(origen, destino)` | `destino` (que no existe) nace como entrada nueva que apunta al inodo del directorio `origen`: un clon sin copiar datos. Vale por el copy-on-write de arriba (cambiar uno arma bloques nuevos; el otro ve los viejos) y porque `fs_remove`/`fs_remove_tree` solo desenlazan y `fs_gc` libera por alcanzabilidad. 0, 7, 13 si `origen` no es directorio, 11 si es la raíz o `destino` existe, 6. Raíz de una zona con `base=` (ZONAS-01, [zonas.md](zonas.md)) |
| `fs_migrate` | pasa un disco versión 1 a versión 2 en el sitio |
| `fs_scrub` | recorre todo y verifica cada CRC (abajo) |

Los códigos positivos de `fs_write` y compañía, y el valor absoluto de
los de `fs_read`: 1 a 5 son los de ATA y de `blk` (5 es CRC, magic o
número de bloque), 6 sin espacio (disco lleno, o directorio con 64
entradas, o 8 snapshots), 7 no está (o falta un directorio intermedio),
8 superbloque, inodo o directorio malo, 9 no cabe (más de 72 KiB),
11 nombre malo o repetido, 12 disco versión vieja (`fs old version`),
13 es un directorio cuando se esperaba un archivo o al revés,
14 directorio no vacío, 16 y 17 el snapshot A o B de `fs diff` no existe, 18 árbol de más de 32
niveles para `fs diff`. `fs cp` y `fs mv` tienen su propia tabla, un código por
causa (21 a 23, 30 a 38, 40 a 44; ver [Copiar y mover](#copiar-y-mover-fs-04)).

## Shell

Las rutas van con `/`; `fs write /a/b/f hola`.

| Comando | Qué hace |
|---|---|
| `fs format` | `fs format ok` |
| `fs mkdir <ruta>` | `fs mkdir ok` |
| `fs create <ruta>` | `fs create ok` |
| `fs write <ruta> <texto>` | `fs write ok` (el texto es el resto de la línea) |
| `fs append <ruta> <texto>` | `fs append ok`: agrega el texto y un `\n` al final (crea el archivo si falta); `fs fail 9` si pasaría de 1024 bytes. Sirve para escribir un manifiesto de zona línea a línea (ZONAS-01, [zonas.md](zonas.md)) |
| `fs cat <ruta>` | `fs live <texto>`, o `fs empty` |
| `fs ls [ruta]` | `fs file <nombre>` o `fs dir <nombre>`, uno por línea, en el orden de creación. Sin ruta: la raíz |
| `fs rm <ruta>` | archivo o directorio vacío. `fs rm ok`. Igual que con `-r`, se niega a borrar `/`, `/zonas` y `/zonas/<nombre>` aunque estén vacías (`fs rm refused: raiz del sistema`, `raiz de zona`) |
| `fs rm -r <ruta>` | borrado recursivo: la carpeta con sus subcarpetas y archivos (o un archivo). `fs rm -r ok`. Libera lo que nadie más usa; lo que un snapshot todavía apunta se queda. `-r` solo es la opción si le sigue una ruta; `/`, `/zonas`, `/zonas/<nombre>` y rutas con `.`, `..` o componentes vacíos se rechazan sin tocar el disco (`fs rm -r refused: raiz del sistema`, `raiz de zona`, `ruta con componente vacio, . o ..`) |
| `fs cp <origen> <destino>` | FS-04: copia un archivo (también con indirecto). `fs cp ok`; reemplaza un destino archivo; `fs cp fail <código> <motivo>` (ver [Copiar y mover](#copiar-y-mover-fs-04)) |
| `fs mv <origen> <destino>` | FS-04: mueve o renombra un archivo o un directorio, también entre directorios, en un solo commit. `fs mv ok`; `fs mv fail <código> <motivo>` |
| `fs snap rm <nombre>` | borra el snapshot y libera los bloques que solo él usaba. `fs snap rm ok`; 7 si no existe. `rm`, `del` y `live` están reservados: no se puede crear un snapshot con esos nombres (11) |
| `fs snap del <nombre>` | lo mismo que `fs snap rm`: `fs snap del ok`; 7 si no existe; 11 sin nombre o con algo más después (`fs snap rm` sin nombre sigue dando 7) |
| `fs diff <A> [B]` | diferencias entre el snapshot A y el B (o el árbol vivo si falta B o es `live`). Ver [Diff](#diff-fs-diff) |
| `fs migrate` | migra un disco v1 a v2. `fs migrate ok snaps=S files=F`; en un disco que ya es v2, `fs migrate not needed` |
| `fs stat <ruta>` | `fs stat file size=N blocks=K ino=I first=B` (o `dir`) |
| `fs stat` | sin ruta: uso del disco. Ver [Uso](#uso-fs-stat-sin-ruta) |
| `fs snap <nombre>` | guarda la raíz (hasta 8). `fs snap ok` |
| `fs snap <nombre> <ruta>` | lee la ruta del snapshot: `fs snap <texto>` |
| `fs rollback <nombre>` | `fs rollback ok` |
| `fs scrub` | ver abajo |
| `fs corrupt <ruta>` | pisa un byte del primer bloque de datos con `ata_write`; el sector de metadatos queda con el CRC viejo |
| `fs blocks`, `fs check` | escribe `m` (600 bytes) y lo relee; `check` solo relee |
| `fs bigw <ruta> <kib> [semilla]` | escribe `kib` KiB (1..72) con un patrón que depende del bloque y de la semilla; imprime `fs big w size=N crc=0x...` |
| `fs bigr <ruta> [semilla]` | lo lee y compara con el patrón: `fs big r size=N crc=0x... ok` (o `bad`) |
| `fs leak` | marca como usado un bloque libre que nadie apunta (para probar el scrub) |
| `fs unmark <n>` | marca libre el bloque `n`, esté en uso o no (para probar el scrub) |

Una lectura de un bloque con CRC malo imprime `fs corrupt detected`
(`fs cat`, `fs snap n ruta`) o `fs fail 5` (`fs bigr`). Un error de
fs sale como `fs fail <código>`; el 12 sale como `fs old version`.

## Scrub

`fs scrub` monta el disco, lee los dos superbloques y recorre todo lo
alcanzable desde la raíz viva y desde cada snapshot: cada inodo, cada
bloque indirecto, cada bloque de datos y cada bloque de directorio,
con `blk_read` (que verifica magic, número y CRC). Después cruza lo
alcanzado con el bitmap. Un bloque compartido se cuenta una vez.

| Línea | Qué significa |
|---|---|
| `fs scrub ok bloques=N` | sin problemas. `N` son los bloques distintos verificados, contando los dos superbloques |
| `fs scrub bad bloque=N` | el bloque `N` no pasó: CRC, magic o número malo, un inodo roto, un puntero fuera del disco, o un bloque que alguien usa pero el bitmap da por libre. Sale una línea por bloque (hasta 16) |
| `fs scrub leak N` | el bloque `N` está marcado como usado y nadie lo apunta (hasta 16 líneas) |
| `fs scrub fail problemas=K bloques=N` | cierra la corrida cuando hubo algún `bad` o `leak`. Si no hay problemas, la última línea es la de `ok` |

Si el inodo o el bloque de directorio no se pueden leer, el barrido no
baja a lo que cuelga de él: esos bloques no se cuentan ni se reportan.
Un disco de versión 1 o sin formato no se recorre (`fs old version`,
`fs fail 8`).

## Migración v1 a v2

`fs migrate` convierte en el sitio un disco versión 1: directorio plano de
hasta 7 archivos de hasta 8 bloques (magic `ADIR`, entradas de 64 bytes),
la raíz viva y hasta 8 snapshots. Un bloque de datos v1 es el contenido, igual
que en v2, así que **se reusa sin copiarlo**: cada archivo gana un inodo
(`AINO`) que apunta a sus bloques y cada raíz gana un directorio v2 con
las mismas entradas y en el mismo orden.

Pasos, en este orden:

1. Monta la copia v1 viva (la de mayor generación con magic, versión 1 y CRC).
   Si algún superbloque ya es v2, no hace nada (`fs migrate not needed`); si
   no hay ninguno, `fs fail 8`.
2. Valida **todas** las raíces sin escribir: magic del directorio, hasta 7
   entradas, nombres que v2 acepta (1 a 15 bytes imprimibles, sin `/`, ni `.`
   ni `..`, no repetidos), tamaño coherente con la cantidad de bloques y cada
   bloque de datos legible con su CRC. Marca en el bitmap todo lo que usan,
   así lo que se asigne después no pisa un bloque en uso aunque el bitmap
   viejo lo diera por libre.
3. Escribe inodos y directorios v2 solo en bloques libres. Un archivo con el
   mismo tamaño y los mismos bloques que otro ya convertido comparte su
   inodo, y una raíz idéntica a otra (un snapshot sin cambios desde entonces)
   comparte su directorio: lo que v1 compartía sigue compartido.
4. Apunta la raíz y cada snapshot a su directorio v2, libera con `fs_gc` los
   directorios v1 que quedaron sin dueño y publica el superbloque v2 con la
   generación siguiente en la otra copia.
5. Reescribe la copia v1 vieja como v2 con la generación anterior. Así un
   disco migrado no conserva ningún superbloque v1 que pudiera volver a
   montarse como viejo.

Hasta el paso 4 el disco sigue siendo v1 y válido: ningún bloque v1 se toca y
el superbloque no cambia. Si algo falla o se corta la luz antes de publicar,
a lo sumo quedan bloques v2 sueltos que v1 da por libres. Códigos de
`fs migrate`: 5 un bloque con CRC malo, 6 no hay lugar para los inodos, 8 no
hay fs o la estructura v1 está rota, 11 un nombre que v2 no acepta (v1 no
validaba los caracteres), más los de ATA. El comando no renombra ni salta
nada: o migra todo o no toca nada.

El tope de bloques sigue siendo 1024. Una migración con 9 raíces de 7
archivos necesita, en el peor caso, 63 inodos y 18 bloques de directorio
libres.

## Diff (`fs diff`)

`fs diff <A> [B]` compara dos raíces, al estilo de `zfs diff`. `A` y `B` son
nombres de snapshot o `live` (el árbol vivo); sin `B`, `B` es el vivo. Las
rutas son completas, desde `/`:

| Línea | Qué significa |
|---|---|
| `+ <ruta>` | está en B y no en A |
| `- <ruta>` | está en A y no en B |
| `M <ruta>` | archivo en los dos, con otro inodo o con otro tamaño |
| `T <ruta>` | cambió de tipo: archivo en uno, directorio en el otro |
| `(sin cambios)` | no hubo ninguna línea de las de arriba |
| `fs diff ok cambios=N` | siempre al final si no hubo error; `N` es la cantidad de líneas `+ - M T` |

- Un directorio agregado sale como `+ <dir>` y después `+` por cada cosa
  que tiene adentro, a cualquier profundidad; uno borrado, igual con `-`.
- Un directorio que está en los dos no sale nunca como `M`: salen sus hijos
  que cambiaron. Si los dos lados apuntan al mismo inodo, por copy-on-write
  el subárbol es idéntico y no se baja.
- `T` no baja: lo que hay dentro del directorio nuevo o del viejo no se
  lista.
- `M` es por inodo o tamaño, no por contenido: reescribir un archivo con
  el mismo texto le da un inodo nuevo y sale como `M`.
- Orden: primero las entradas de A en el orden de su directorio (`-`, `M`,
  `T`, y lo de adentro de los directorios que difieren), después las de B
  que A no tiene (`+`).

El recorrido no asigna memoria: una pila de 32 niveles en `.bss` (inodo de
cada lado, modo, fase, índice y largo de la ruta) y dos tablas de directorio
de 2 KiB, una por lado, las del nivel de arriba; al volver de un hijo se
recargan las del padre.

Códigos (`fs fail <n>`), uno por causa:

| Código | Causa |
|---|---|
| 11 | argumentos malos: falta A, un tercer argumento, o un nombre de más de 11 bytes |
| 16 | el snapshot A no existe |
| 17 | el snapshot B no existe |
| 18 | un árbol de más de 32 niveles (se puede armar con clones) |
| 1..5, 8, 12 | los de siempre al leer: disco, CRC (5), estructura mala o un ciclo de directorios (8), disco v1 (12) |

Se revisa en ese orden: argumentos, montar, A, B. Si un error salta en
medio del recorrido, las líneas ya impresas quedan y no sale la línea `ok`.

## Uso (`fs stat` sin ruta)

```
fs stat total=T usados=U libres=L snaps=S
fs stat vivo=V solo_snaps=X sistema=Y huerfanos=H
fs stat zona <nombre> bloques=N
fs stat zona <nombre> bloques=N cuota=Q
```

- `total`: bloques del disco (`limit`, tope 1024). `usados`: bits en 1 del
  bitmap. `libres = total - usados`. `snaps`: snapshots en la tabla.
- `vivo`: bloques alcanzables desde la raíz viva. `solo_snaps`: alcanzables
  desde algún snapshot y no desde la viva (lo que se libera si se borran
  todos). `sistema`: los bloques 0 a 3 (`disk` y los dos superbloques).
  `huerfanos`: marcados y que nadie alcanza (`fs leak`; `fs scrub` los dice).
- Siempre `usados = sistema + vivo + solo_snaps + huerfanos`, y
  `fs scrub ok bloques=` da `2 + vivo + solo_snaps`.
- Una línea `zona` por cada directorio de `/zonas` (si existe), en el orden
  del directorio: lo alcanzable desde `/zonas/<nombre>`, con su inodo. Dos
  zonas que comparten bloques (un clon con `base=`) los cuentan las dos, así
  que la suma puede pasar de `vivo`.
  Con `cuota=Q` si la zona viva de ese nombre tiene cuota de disco (ver
  «Cuota de disco por zona»).
- Borrar un snapshot sube `libres` y baja `solo_snaps` en lo mismo: los
  bloques que solo ese snapshot sostenía.
- `fs fail 8` si el barrido encuentra algo roto o un bloque alcanzable que el
  bitmap da por libre; `fs scrub` dice cuál. No imprime cuentas a medias.

`fs stat <ruta>` sigue igual; `fs stat /` sigue siendo 11.

## Cuota de disco por zona (ZONA-QUOTA-01)

Una zona puede tener un tope de bloques para su árbol `/zonas/<nombre>`
(`zone dquota <nombre> <bloques>`, `dquota=` en el manifiesto; docs/zonas.md,
«Cuota de disco»). El formato del disco no cambia: la cuota es un dato de la
zona, no del fs.

El fs pone dos cuentas que solo leen (`fs.lap`):

- `fs_tree_blocks(dir)`: los bloques alcanzables desde `dir` con su inodo,
  lo mismo que la línea `fs stat zona`;
- `fs_write_delta(ruta, largo)`: cuánto cambiaría ese número si
  `fs_write(ruta, largo)` saliera bien: `1 + ceil(largo / 512)` (inodo y
  datos, más el indirecto si pasa de 16 bloques), menos los bloques del
  archivo que reemplaza, más uno si el directorio padre pasa a necesitar otro
  bloque (cada 16 entradas). Los directorios de la cadena hasta la raíz se
  reescriben con el mismo tamaño y no suman.

Desde FS-04, `fs cp` y `fs mv` del shell hacia `/zonas/<nombre>/...` también
miran la cuota de esa zona antes de asignar nada (código 44; ver [Copiar y
mover](#copiar-y-mover-fs-04)). `fs write` y `fs append` del shell siguen sin
mirarla.

La syscall 6 de una zona con cuota llama a las dos **antes** de
`fs_write`: si no cabe devuelve -122 (`ZONE_E_DQUOTA`) sin haber asignado
nada, así que el archivo de antes sigue igual y `fs scrub` sale limpio. Si la
cuenta misma falla da el código de fs que daría la escritura (-7 sin el
directorio, -8 algo roto, -5 E/S...), nunca -122. Los snapshots no cuentan
para la cuota.

## Copiar y mover (FS-04)

`fs cp <origen> <destino>` y `fs mv <origen> <destino>` (`fs_cp`, `fs_mv`
en `fs.lap`). Las dos validan todo en el árbol vivo **sin escribir nada** y
recién después asignan bloques; el disco cambia en **un solo commit** del
superbloque (la generación sube exactamente 1). Si algo falla a mitad de
camino (disco lleno), no se publica: el superbloque del disco queda igual,
los bloques que se alcanzaron a escribir siguen libres en su bitmap y la
operación siguiente vuelve a montar. No queda árbol a medias ni bloques
filtrados (`fs scrub` da la misma cuenta y `huerfanos=0`).

**`fs cp`** copia un archivo regular, con bloques directos o con indirecto
(hasta 72 KiB): lee cada bloque del origen con su CRC (`fs_read_ino`) y escribe
bloques nuevos con un inodo nuevo (`fs_file_store`), como `fs write`. El
origen, sus bloques y los snapshots no se tocan, y la copia no comparte ni
un bloque con el origen: cambiar uno no cambia al otro. Si `destino` ya es un
archivo, la entrada pasa al inodo nuevo en el mismo commit y `fs_gc` libera el
viejo si nadie más lo usa (un snapshot lo sigue viendo). No copia directorios.

**`fs mv`** mueve o renombra un archivo o un directorio con todo lo de abajo,
también entre directorios distintos, **sin copiar datos**: la entrada nueva
apunta al mismo inodo. Hace dos subidas con `fs_climb` (la mitad de
`fs_publish` que reescribe la cadena de directorios hasta una raíz nueva sin
publicarla): primero saca el origen de su padre; después, en ese árbol
intermedio, pone la entrada en el padre del destino. Recién ahí corre un solo
`fs_gc` (que suelta los directorios intermedios) y un solo `fs_commit`. Hasta
ese commit el disco tiene el árbol de antes: se ve el movimiento entero o
nada. Un destino que existe se pisa solo si es del mismo tipo (archivo sobre
archivo; directorio sobre directorio **vacío**). Mover algo sobre sí mismo
(`fs mv /a /a`, también `/a/`) no hace nada y da ok. Mover un directorio
dentro de sí mismo o de su subárbol (`fs mv /a /a/b`) se rechaza mirando los
nombres: con copy-on-write un clon (`fs_clone_dir`) apunta a un inodo que no
cambia, así que no hay ciclos que buscar por inodo. Renombrar dentro de un
directorio lleno (64 entradas) entra, porque sacar el origen deja el lugar.
La entrada movida va al final del directorio destino.

**Cuota de zona.** Si el destino cae en `/zonas/<nombre>/...` y la zona viva
de ese nombre tiene `dquota`, se cuenta antes de asignar nada (como la syscall
6): `fs cp` con `fs_write_delta`; `fs mv` desde afuera de esa zona suma todo
lo que alcanza el origen (una cota: lo que ya comparte con la zona se cuenta
igual), más un bloque si el directorio crece, menos lo del destino que se
pisa. Un `fs mv` dentro de la misma zona no se cuenta. Si no cabe: 44, sin
publicar.

Salida: `fs cp ok`, `fs mv ok`; un error, `fs cp fail <código> <motivo>` (o
`fs mv fail ...`), con un código y un motivo por causa (regla `sshhole`); el
12 sale como `fs old version`. Las rutas protegidas son las mismas que
rechaza `fs rm -r` (`fs_rm_guard`), y se miran antes de tocar el disco.

| Código | Motivo | Causa |
|---|---|---|
| 11 | `argumentos` | falta el origen o el destino, sobra un argumento, o una ruta de más de 63 bytes |
| 21 | `origen-raiz` | el origen es `/` |
| 22 | `origen-zona` | el origen es `/zonas` o `/zonas/<nombre>` |
| 23 | `origen-componente` | el origen trae un componente vacío (`a//b`), `.` o `..` |
| 30 | `origen-nombre` | el origen tiene un nombre que el fs no acepta (más de 15 bytes, bytes raros, más de 8 niveles) |
| 7 | `origen-inexistente` | el origen no existe (o falta un directorio de su camino, o su camino pasa por un archivo) |
| 31 | `destino-raiz` | el destino es `/` |
| 32 | `destino-zona` | el destino es `/zonas` o `/zonas/<nombre>` |
| 33 | `destino-componente` | el destino trae un componente vacío, `.` o `..` |
| 40 | `destino-nombre` | el destino tiene un nombre que el fs no acepta |
| 41 | `destino-sin-padre` | el directorio padre del destino no existe |
| 42 | `destino-padre-archivo` | el camino del destino pasa por un archivo (`fs cp /a/f /a/f/x`) |
| 34 | `origen-directorio` | `fs cp`: el origen es un directorio |
| 35 | `destino-directorio` | `fs cp`: el destino ya existe y es un directorio |
| 36 | `archivo-sobre-directorio` | `fs mv`: un archivo sobre un directorio que existe |
| 37 | `directorio-sobre-archivo` | `fs mv`: un directorio sobre un archivo que existe |
| 14 | `directorio-no-vacio` | `fs mv`: el destino es un directorio que no está vacío |
| 38 | `dentro-de-si-mismo` | `fs mv`: un directorio dentro de sí mismo o de su propio subárbol |
| 43 | `directorio-lleno` | el directorio del destino ya tiene 64 entradas |
| 44 | `cuota-de-zona` | no cabe en la cuota de disco de la zona del destino |
| 6 | `sin-espacio` | el disco no tiene bloques libres |
| 5 | `crc` | un bloque con CRC, magic o número malo |
| 8 | `fs-roto` | superbloque, inodo o directorio malo |
| 1..4 | `disco` | errores de ATA y de `blk` |

## Borrado recursivo (`fs rm -r`)

`fs_remove_tree` (FS-03, revisado en FS-04 sin cambios de código) primero
mira la ruta sin tocar el disco (`fs_rm_guard`): `/` o ruta vacía es 21
(`fs rm -r refused: raiz del sistema`), `/zonas` y `/zonas/<nombre>` 22 (`raiz
de zona`), un componente vacío, `.` o `..` 23 (`ruta con componente vacio, .
o ..`); 24 y 25 los usa `zone rm`. Una ruta que no existe es 7 (`fs fail 7`).
Si pasa, saca la entrada de su padre y publica (`fs_publish`): un solo
commit. Lo de abajo no se recorre para borrarlo: queda sin dueño y `fs_gc`
pone en cero el bit de cada bloque que ya no alcanza ni la raíz viva ni
ningún snapshot. Lo que un snapshot todavía apunta se queda, intacto. El
barrido de alcanzabilidad (`fs_reach_run`) no asigna memoria: usa el mapa
`fs_reach` (128 bytes) y la pila fija `fs_stk` de 1100 entradas en `.bss`;
cada bloque entra a la pila una sola vez (lo marca antes), así que con el
tope de 1024 bloques no se llena, y si se llenara cuenta un bloque malo y
`fs_gc` no libera nada. Si el barrido encuentra algo roto no libera nada.

## Qué no hace

- No migra de v2 a v1 (no hay vuelta atrás una vez publicado).
- No hay locks. Los buffers del fs son globales: el shell está bloqueado
  mientras corre `zone exec` o `zone pair`, pero dos procesos de `zone pair`
  que escriban a la vez entran al fs por syscall uno tras otro, sin
  reentrar (un cambio de proceso no ocurre dentro de la syscall).
- No guarda fechas, permisos ni nombres de más de 15 bytes.
- `fs cp` no copia directorios (no hay `cp -r`: 34) y `fs mv` no pisa un
  directorio con contenido (14). La cuota de `fs mv` hacia una zona es una
  cota: cuenta todo lo que alcanza el origen aunque parte ya esté en la zona.
- `fs snap rm` (o `del`) y `fs rm -r` liberan por alcanzabilidad (`fs_gc`): si el
  barrido encuentra un bloque malo no libera nada y el espacio se filtra
  hasta que el disco se repare. `fs rm -r` rechaza `/`, `/zonas` y la raíz de
  una zona (`/zonas/<nombre>`), exista o no. `fs rm` (sin `-r`) de una raíz de
  zona vacía sí la borra y deja a la zona sin raíz.
- El barrido de `fs_gc` lee todos los directorios e inodos alcanzables en
  cada escritura: cuesta tiempo con muchos archivos.
- No tiene nada especial para las zonas: los manifiestos guardados
  (ZONA-PERSIST-01, `/etc/zonas/<nombre>`, ver docs/zonas.md) son archivos
  normales, con snapshots y rollback como cualquier otro.

## Prueba

`make qemu-fs2-test` (también dentro de `make qemu-test`) corre
`tests/qemu_fs2_test.sh` en un disco nuevo: mkdir de tres niveles, un
archivo de 64 KiB con el mismo checksum al escribir y al leer, 30
archivos en un directorio, snapshot + cambio profundo + rollback, un
snapshot que sostiene un archivo borrado, reinicio de QEMU con el mismo
`data.img`, un sector de datos y uno de inodo pisados desde afuera que
`fs scrub` nombra, un `leak` y un bloque libre en uso, y un disco
versión 1 que da `fs old version`. La historia corta de la etapa 5
(formato, `a` con `v1`, snapshot `s1`, `a` con `v2`, rollback, dos
bloques, reinicio, `fs corrupt`) sigue en `tests/qemu_shell_test.sh`.

## Prueba FS-03

`make qemu-fs3-test` (también dentro de `make qemu-test`) corre
`tests/qemu_fs3_test.sh`. El disco v1 se arma con `scripts/mkv1.c` (C, sin
Python): escenarios `std` (2 snapshots, un archivo que solo vive en un
snapshot, uno vacío, uno de 8 bloques, 7 archivos vivos), `full` (8
snapshots, 9 raíces), `badname` (un archivo `x/y`) y `badcrc` (un bloque
pisado). Comprueba, con las cuentas hechas a mano:

- v1: `fs ls`, `fs write`, `fs scrub` y `fs snap` dicen `fs old version` y no
  cambian el disco. `fs migrate` da `files=10` y `scrub ok bloques=36` (std)
  o `files=15` y `bloques=50` (full); los dos superbloques quedan en v2;
  texto, 600 bytes y 4 KiB (con el CRC que calculó `mkv1`) y los archivos de
  cada snapshot, intactos; sobrevive a un reinicio; el segundo `migrate` no
  hace nada; `badname` y `badcrc` se rechazan (11 y 5) con los superbloques
  byte a byte iguales.
- `fs snap rm`: tres snapshots que comparten bloques entre sí y con el vivo
  (archivos de 20 KiB con bloque indirecto). Borrarlos libera 2, 44 y 44
  bloques (los exclusivos de cada uno); `fs rollback` a lo que quedó trae los
  archivos intactos después de escribir un archivo grande encima; el scrub
  final (116) coincide con un disco de control con el mismo contenido y sin
  snapshots. Ocho snapshots, el noveno falla (6), borrar uno de en medio
  libera el lugar.
- `fs rm -r`: árbol de 325 bloques (subcarpetas, 64 y 72 KiB, un directorio
  de 2 bloques); el scrub vuelve a la cuenta de antes (6). Con un snapshot
  encima no libera lo que el snapshot usa (333 bloques, el rollback trae los
  archivos con su patrón) y al borrar el snapshot se libera todo.

Con un segundo argumento (o `V1_KERNEL_IMG`) apuntando a la imagen de un
kernel anterior a FS-02 (`git worktree add <dir> d122028^` y `make all
COPIHUE=<copihue>`), agrega la sección D: ese kernel v1 real lee el disco de
`mkv1` (valida el formato del generador) y escribe un disco v1 que el kernel
nuevo migra.

## Prueba FS-03 (diff, snap del, stat)

`make qemu-fs03-test` (también dentro de `make qemu-test`) corre
`tests/qemu_fs03_test.sh`: un árbol, `snap1`, cambios con `+`, `-`, `M` y `T`
(archivo a directorio y al revés), `snap2`, cambios en el vivo; `fs diff` en
todas las combinaciones (también al revés y `live`) con las líneas exactas;
los códigos 11, 16 y 17; `fs snap del snap1` libera los 17 bloques que solo él
tenía (libres +17, solo_snaps -17) y lo compartido se sigue leyendo; tres
zonas con sus bloques contados a mano; un inodo de directorio pisado desde
afuera da `fs fail 5` en `fs diff`, y un bloque en uso marcado libre, `fs fail
8` en `fs stat`. Cada `fs stat` cuadra con el bitmap y con `fs scrub`.
`tests/qemu_shellpreempt_test.sh` comprueba además que `fs diff` y `fs stat`
corren con una zona en segundo plano y `fs snap del` no.

## Prueba FS-04 (cp, mv, rm -r)

`make qemu-fs04-test` (también dentro de `make qemu-test`) corre
`tests/qemu_fs04_test.sh`. La generación publicada se lee del `data.img`
desde el host (offset 8 de los LBA 4 y 6) con `dd` y `od`, para comprobar que
cada operación es un solo commit y que un rechazo no publica nada.

- `fs cp`: un archivo chico (+3 bloques: inodo, dato y el primer bloque de un
  directorio vacío) y uno de 14 KiB con indirecto (`fs bigw`, +30: 28 datos,
  indirecto e inodo) con el mismo CRC al leer (`fs bigr`), inodo y primer
  bloque propios (`fs stat`); cambiar la copia o el origen no toca al otro y
  los snapshots siguen viendo lo de antes (`fs diff` exacto, `fs snap <n>
  <ruta>`, `fs rollback`). Un destino archivo se reemplaza y el viejo se
  libera. Los 14 rechazos (7, 34, 35, 41, 42, 21, 22, 23, 31, 32, 33, 30, 40,
  11), 43 con un directorio de 64 entradas (renombrar adentro sí entra) y 6
  con el disco lleno: ninguno publica y el scrub no cambia.
- `fs mv`: un archivo entre subdirectorios (mismo inodo, +1), un directorio
  con un archivo de 12 KiB a otro subdirectorio con un snapshot encima (+4: raíz
  y directorio nuevos; `fs diff` da exactamente los `-` y `+` del movimiento y
  el snapshot sigue leyendo lo viejo), un renombre y un directorio vacío
  pisado: un commit cada uno. Rechazos 21, 38 (tres formas), 36, 37, 14, 7, 41,
  42, 22, 31, 32, 23, 33, 30, 40 y 11 sin publicar; `fs mv /a /a` no hace nada.
  Todo sigue igual tras reiniciar QEMU.
- `fs rm -r` con un snapshot tomado antes: libera exactamente los 6 bloques
  que el árbol vivo no compartía, `solo_snaps` queda en 52 (el árbol de 50 y la
  raíz del snapshot), el snapshot está intacto (`fs diff`, `fs snap`, `fs
  rollback` con el patrón de 20 KiB) y, borrado el snapshot, el scrub vuelve a
  la cuenta de antes. `/`, `/zonas`, `/zonas/<nombre>`, `..` y rutas
  inexistentes se rechazan sin publicar.
- Cuota de zona: `fs cp` y `fs mv` hacia una zona con `dquota=4` dan 44 si no
  caben; dentro de la zona y hacia afuera pasan; con más cuota, entra.
