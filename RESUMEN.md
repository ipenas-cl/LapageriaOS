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


# RED-04: candado fino durmiente LK_NET para la red concurrente

Rama `red-04`, desde `1e23eeb` (main, PR 87: ZONA-PERSIST-01). Sin push ni
PR. Pin de Copihue sin cambios (`COPIHUE_COMMIT ?= v0.45.34`). Nada de
Python: el kernel en Copihue y la prueba en bash. Copihue alcanzó para todo,
sin rodeos.

## Inventario (cómo estaba en `1e23eeb`)

- **lock.lap**: tres candados durmientes (`LK_FS`, `LK_ZONE`, `LK_CON`). La
  red no tenía candado: las syscalls 12..22 corren enteras con IF = 0 y el
  shell solo la leía (`net|udp|tcp stat`). `lock` los imprimía en ese orden.
- **shell.lap**: `bg_cmd_ok` dejaba pasar solo `net stat`, `udp stat` y
  `tcp stat`. Lo demás de red daba `shell busy`. `cmd_locks` no tomaba nada
  para la red. No hay comando `http`: el servidor es el programa httpd de
  anillo 3.
- **net.lap**: `net` (arma, prueba ARP, eco y descarte, y apaga), `net up`,
  `net down`, `net hold N`, `net stat`. No había ping ni ARP con el chip ya
  prendido.
- **udp.lap / tcp.lap**: `udp test` y `tcp test` llaman a `udp_reset` y
  `tcp_reset` (borran todos los sockets), `tcp fault` pierde o reordena
  segmentos de todos, y `udp|tcp plant` escriben programas con `exec_buf`.
  Las esperas (`udp_park`, `tcp_park`, `lk_sleep`) ya soltaban los candados de
  la syscall al ceder la CPU.
- **usermode.lap**: `sys_user` → `lk_sys_enter` → cuerpo → `lk_drop_owner`.
- **sched.lap**: `switch_to` y `bg_leave` sueltan lo de la syscall;
  `release_proc` → `lk_slot_gone`.
- **Pruebas**: `qemu_shellpreempt_test.sh` parseaba la línea de `lock`
  (`zone=libre con=libre`, `parks fs=`, `zone=`, el `usage`). Las demás de
  red no lo miran.

## Diseño

- `LK_NET` (índice 2; `LK_CON` pasa a 3 para seguir siendo el último).
  Protege la tabla de sockets UDP, los TCB de TCP, `net_on`, `net_gw` y los
  contadores de `stat` tal como los ven una syscall o el shell. Los anillos
  RX/TX y el búfer de envío del e1000 siguen con `irq_save`: la IRQ nunca toma
  un candado durmiente, porque se podría trabar contra el dueño interrumpido.
- **Orden estricto** FS → ZONE → NET → CON. `lk_shell_take` recorre los bits
  en ese orden. Tomar uno de menor rango que otro ya tomado (CON aparte) suma
  `lk_order` (`desorden=`). Solo `lock hold|run` anida a propósito
  (`lk_hold_on`). Las pruebas exigen `desorden=0`.
- **Syscalls**: 12..15 y 17..22 → `LKB_NET`; 14 → `LKB_NET | LKB_CON`; 16
  (ticks) nada. No hubo que tocar udp.lap ni tcp.lap: la syscall que duerme ya
  vuelve a ejecutar el `syscall` desde cero, y `lk_sys_enter` retoma `LK_NET`
  (o espera con `lk_park` si lo tiene el shell).
- **Shell**: `net`, `udp`, `tcp` → `LKB_NET`; `udp|tcp plant` → `LKB_FS`;
  `zone halt|destroy` → `LKB_ZONE | LKB_NET` (cierran sockets en
  `release_proc`). `net ping` y `net arp` nuevos: envían con IF = 0 y
  `LK_NET`, sueltan `LK_NET` entero mientras esperan la respuesta
  (`lk_shell_pause`) y lo retoman al despertar (`lk_shell_unpause`).
- **Resultados distintos** (`sshhole`): `net <arp|ping> ok ticks=<n>`,
  `fail off` (chip apagado), `fail tx` (DD), `ping fail csum`, `fail tmo`
  (sin respuesta), y `shell busy` solo para los exclusivos.

| Comando | Con zonas en segundo plano |
|---|---|
| `net stat`, `udp stat`, `tcp stat` | sí (`LK_NET`) |
| `net ping`, `net arp` (nuevos) | sí (`LK_NET`, suelto durante la espera) |
| `udp plant`, `tcp plant` | sí (`LK_FS`) |
| `net`, `net up`, `net down`, `net hold` | exclusivos: arman, reinician, apagan o callan el e1000 compartido |
| `udp test`, `tcp test` | exclusivos: `udp_reset`/`tcp_reset` borran los sockets de las zonas |
| `tcp fault ...` | exclusivo: pierde o reordena segmentos de todas las zonas |

## Prueba

`tests/qemu_red04_test.sh` (detalle en docs/red.md, «RED-04»). Contra
`1e23eeb`, armada en un `git worktree` temporal en `/tmp/red04-base-check`
(borrado al terminar), **falla** (salida 1): `net ping` con zonas en segundo
plano da `shell busy: zonas en segundo plano`, y después faltan `lock hold
net`, `net live`, etc. En `red-04` pasa: tres corridas seguidas sin falla,
antes de la corrida completa.

Hallazgo que no es de RED-04: con dos clientes del host pidiendo páginas sin
pausa, los 8 TCB se llenan (las conexiones que cierra httpd quedan en
FIN_WAIT/TIME_WAIT), y un SYN sin bloque libre recibe RST|ACK, como está
documentado (`tcp stat full`, curl 52 o 56). La base hace lo mismo (3 + 3 de
60). La prueba pide con 0,1 s de pausa y admite solo ese error, y solo si
`full` creció. Un cuelgue (curl 28) o una página de otra zona es FAIL.

`make qemu-test` completo (UEFI incluido): **360 `ok`**, 0 FAIL, 0 SKIP.

| | `1e23eeb` | RED-04 |
|---|---|---|
| `stage2.bin` | 2521 B | 2521 B (tope 4096) |
| `kernel.bin` | 870297 B | 874677 B (+4380), 1709 sectores (tope 8192) |
| `.bss` | 1064833 B | 1064865 B (+32) |
| fin de imagen | `0x5d871a` | `0x5d9856` (tope `0x800000`) |

## Qué NO se hizo

- No hay cuota de red por zona ni más TCB: la tabla llena con carga
  sostenida sigue siendo RST|ACK.
- `net up` sigue exclusivo aunque con el chip apagado no lo use nadie: un
  `net up` que falla llama a `net_down`, que borra los sockets de todos.
- `trace` sigue fuera de `bg_cmd_ok` (no es de red). La prueba lo lee con las
  zonas ya terminadas.

## Pedidos a Copihue

Ninguno.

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

# DTRACE-02: agregaciones en vivo y diagnóstico de la entrada perdida (`vesion`)

Rama `dtrace-02`, empezada desde `41128de` (main, PR 84: DTRACE-01). Sin push
ni PR. Pin de Copihue sin cambios (`COPIHUE_COMMIT ?= v0.45.34`). Sin Python:
kernel y programas en Copihue, pruebas en bash/awk.

## Parte 1: `vesion` en vez de `version`

`verify-full-qemu-2.log`: `FAIL 'version' -> 'Copihue'`; el shell recibió
`vesion` y respondió `unknown command: vesion`.

**Por dónde llega la entrada.** Por el teclado PS/2: `tests/qemu_shell_test.sh`
teclea cada carácter con un `sendkey` del monitor de QEMU (IRQ1 → `irq_kbd` →
`kbd_on_scancode` → cola de 128 → `kbd_getc` → `read_line`). COM1 es solo
salida (`-serial file:`); el kernel no lee el RX de COM1 (`console.lap` solo
tiene `serial_init` y `serial_putc`), así que un búfer circular RX no
arreglaba nada.

**Dónde se perdió la `r`: en el anfitrión, antes de QEMU.**

- La corrida mala tiene `kbd_irqs 161`; en los logs de `lapageriaos-work/`,
  todas las corridas buenas de esta versión del script dan **163** (las de
  versiones más viejas, con menos teclas, 151). Faltan exactamente
  2 IRQ1: el make y el break de una tecla. El guest nunca recibió una
  interrupción de la `r`: no la perdió la cola ni `read_line`.
- En la línea 26 del log, justo entre el `ok` de `kB!` y los casos del shell:
  `socat[48553] E connect(... mon.sock): Connection refused`. Es el único error
  y cae en los casos tecleados.
- `mon()` (copiado en 23 pruebas) era `echo "$1" | socat - UNIX-CONNECT:"$MON"
  >/dev/null`: un socat nuevo por tecla y el error ignorado. El monitor de QEMU
  (`-monitor unix:...,server,nowait`) atiende a un cliente por vez; con la
  máquina cargada (otras QEMU corriendo a la vez), el socat siguiente puede
  llegar antes de que QEMU cierre el anterior y el `connect()` se rechaza. El
  `sendkey r` no se entregó.
- Reproducido: dos emisores con el `mon()` viejo contra un monitor, 300
  conexiones, **35 rechazadas** (20/150 y 15/150) con el mismo mensaje `E
  connect(...): Connection refused`.

La cola del teclado se revisó igual: es de un productor (IRQ1) y un consumidor
(el shell), con índices `volatile`, sin carrera. La única pérdida posible era
la cola llena, y era silenciosa.

**Arreglos.**

1. `tests/qemu_mon.sh` (commit 1): un `mon()` compartido por las 23 pruebas.
   Reintenta solo si el socat falló en el `connect()` (QEMU no leyó nada: el
   reintento no duplica la tecla); cualquier otro error, o 100 intentos, es
   FAIL de la prueba. Ninguna tecla se pierde en silencio. `MON_RETRIES` cuenta
   los reintentos.
2. Kernel (commit 2): `kbd_push` con la cola llena suma `kbd_lost` (antes tiraba
   la tecla sin rastro) y `kbd_chars` cuenta las que entraron; `irqs` imprime
   `kbd_irqs`, `kbd_chars` y `kbd_lost`.
3. Prueba de ráfaga en `tests/qemu_dtrace2_test.sh` (r1..r4): seis comandos en
   bloques de 8 teclas por una sola conexión al monitor; tecleo anticipado
   durante `spin 400` con las sondas `pit` e `irq-kbd` prendidas (carga de
   interrupciones); contabilidad exacta (343 caracteres tecleados = `kbd_chars`
   +343, `kbd_lost` +0, `kbd_irqs` +686); y un desborde a propósito (140 teclas
   con el shell en `spin`: 127 entran, `kbd_lost` +13).

Las teclas van en bloques de 8 con pausa porque la cola de entrada de QEMU es
corta: un bloque de cientos de teclas se perdería dentro de QEMU, antes del
guest, y eso no prueba nada del kernel.

## Parte 2: DTRACE-02, agregaciones en vivo

`src/kernel/copihue/trace.lap` (commit 3). Detalle en `docs/trace.md`, sección
«Agregaciones en vivo».

- Tablas fijas en la `.bss`, escritas en `trace_hit_z` con el mismo
  `trace_lock` (irq_save, sin espera), solo con eventos grabados (sonda elegida,
  maestro prendido, filtro pasado): `agg_probe[21]`, `agg_zone[8]`,
  `agg_pz[21*8]`, `agg_sysz[65*8]` (`sys-enter` por syscall y zona; la fila 64
  junta las demás) y `agg_zbad`. En total unos 6 KiB.
- Histograma log2 de 24 cubos del delta de `rdtsc` entre `sys-enter` y
  `sys-exit`, por ranura de proceso: bandera `agg_pv[ranura]` explícita
  (nunca `tsc == 0` como «no hay»), y el par exige mismo pid, mismo nr y la
  misma generación (sube al cambiar sondas, maestro o filtro y en `agg clear`).
  Sin pareja suma `unmatched`; `min`/`max` solo valen con `n > 0`; un delta
  negativo iría a `neg`.
- Shell: `trace agg`, `trace agg hist`, `trace agg clear`. `trace clear` vacía
  solo el anillo; `trace agg clear` solo las agregaciones.
- Syscall 23 (solo la zona global, -70 para las demás): op 9 lee una celda
  (clase 0 sonda, 1 zona, 2 sonda/zona, 3 syscall/zona, 4 cubo, 5 resumen) y
  op 10 vacía. Códigos distintos: -22 argumento, -72 sonda inexistente, -71
  zona inexistente, -73 `TRACE_E_EMPTY` (min/max sin datos), -16 ocupado.
- `src/user/dag.lap` (AXE2, `trace plant`): desde una zona las siete ops de
  agregación dan -70; desde la global, bordes, su foto (= `trace agg`) y op 10.
- `src/user/traza.lap` (commit 5): `traza ptr` probaba que la op 9 era
  desconocida (-22); ahora usa la 11. `qemu_trace_test.sh` falló con `ptr bad`
  en la primera corrida completa por esto.

Copihue v0.45.34 compiló todo sin cambios ni pedidos nuevos.

## Commits en `dtrace-02`

| Commit | Qué |
|---|---|
| `275b2f6` | 1: arnés: `mon()` compartido que no pierde teclas (causa de `vesion`) |
| `9088454` | 2: teclado: `kbd_chars` y `kbd_lost` |
| `e67c040` | 3: agregaciones en vivo, `trace agg`/`hist`/`clear`, syscall 23 ops 9 y 10, `dag` |
| `cd2b7c5` | 4: `tests/qemu_dtrace2_test.sh` (`make qemu-dtrace2-test`, en `make qemu-test`) |
| `dfe99b1` | 5: `traza ptr`: la op desconocida pasa de la 9 a la 11 |
| (este) | 6: docs, CHANGELOG, README y RESUMEN; resultados de la prueba |

Autor de todos: Ignacio Peña `<5396413+ipenas-cl@users.noreply.github.com>`.

## `tests/qemu_dtrace2_test.sh`

**Contra la base `41128de`** (`../dtrace02-base`, compilada con el mismo
Copihue v0.45.34): **FALLA**, `FAIL: qemu_dtrace2_test: 55 fallas`, salida 1
(`docs/dtrace2-vs-base-41128de.log`). `trace agg` es `trace bad cmd`, `irqs` no
tiene `kbd_chars`/`kbd_lost`, `trace plant` no escribe `dag` (`zone fail 51
programa-inexistente`). En la base las líneas de la ráfaga (r2) sí llegan
enteras: el kernel no perdía teclas; falla la contabilidad, que no existía.

**En `dtrace-02`**: **PASA**, 14 `ok` y 0 FAIL
(`docs/dtrace2-vs-dtrace-02.log`, dentro de `make qemu-test`):

- (a) agregaciones vacías al arrancar, los 24 cubos con sus rangos;
- (r1)–(r4) ráfaga y tecleo anticipado: 0 caracteres perdidos; desborde
  contado (13);
- (b) `dag` en la zona 1: `trace agg` = el anillo celda por celda (82 eventos)
  y `trace agg hist` = el histograma que sale de emparejar el dump, cubo por
  cubo (n=34, unmatched=0); ops 9 y 10 desde la zona dan -70 con su
  `zone-deny`, y las agregaciones no se vaciaron;
- (c) `trace clear` deja las agregaciones; `trace agg clear` deja el anillo;
- (d) maestro apagado no mueve nada; filtros de zona, pid y sonda (con `ev
  sys-exit`: hist vacío y unmatched = 34);
- (e) `exec dag` en la global: bordes -22/-71/-72/-73, foto `[81 81 34 34]` =
  `trace agg`, op 10 vacía y deja el anillo;
- (f) bordes del comando.

## Batería

`make clean && make qemu-test` completo en este árbol (Copihue v0.45.34, OVMF
`/opt/homebrew/share/qemu/edk2-x86_64-code.fd`, UEFI incluido): **339 `ok`, 0
`FAIL`, 0 `SKIP`**, salida 0. Cuadra con los 325 que el RESUMEN de DTRACE-01
da para su batería (no se volvió a correr la batería completa sobre
`41128de`) más los 14 de `qemu_dtrace2_test.sh`. Pasan `qemu_uefi_test.sh`, `qemu_uefi_blk_test.sh`,
`qemu_bigkernel_test.sh` y los dos `qemu_cpu_test.sh`. Las únicas apariciones de
«FAIL» en la salida están dentro de líneas `ok` (la de `-icount` «sin FAIL» y
las tres `uefi: FAIL step=...` que la prueba de UEFI espera a propósito).

## Tamaños

`make clean && make all`, Copihue v0.45.34.

| | `41128de` | `dtrace-02` |
|---|---|---|
| `stage2.bin` | 2521 B | 2521 B (tope 4096) |
| `kernel.bin` | 811573 B | 844701 B (+33128), 1650 sectores (tope 8192) |
| `.bss` | 1050673 B | 1062681 B (+12008) |
| fin de imagen | `0x5c6a66` | `0x5d1ab6` (tope `0x800000`) |
| `traza` (AXE1, código) | 3927 B | 3927 B (tope 4080) |
| `dag` (AXE2) | — | 4144 B (texto 4096, imagen 4112, memoria 4112, 2 páginas, 967 escrituras) |

## Qué queda fuera

- Histograma por zona o por syscall, agregaciones por pid y claves arbitrarias
  al estilo D.
- Las agregaciones no tienen lectura delegada a una zona (todo -70).
- La cola del teclado sigue en 128; un desborde ahora se cuenta, no se evita.

# PIN44: pin de Copihue v0.45.34 → v0.45.44

Rama `pin-v0.45.44`, desde `44cfa71` (main, PR 88: FS-03). Pin nuevo:
`COPIHUE_COMMIT ?= v0.45.44`, commit `676307499c3db5d97347c2c25448efca2934e490`
(la etiqueta `v0.45.44` de `ipenas-cl/copihue` apunta directo a ese commit;
`git -C build/copihue rev-parse HEAD` y `copihue --version` → `Copihue 0.45.44`).
Sin Python: kernel en Copihue, pruebas en bash. Sin `import` nuevos en
`kernel.lap` (sigue con 62).

## Compilación

- `boot.lap` compila con `--boot`: el arreglo del acumulador de v0.45.44
  (hallazgos 163 a 166) cubre los 6 errores que daban v0.45.40 a v0.45.42.
- Un solo error nuevo, el esperado: `build/stage2.lap:276:27: error:
  'cpuid(2147483648) < 2147483649' in bits 16: the comparison is signed, and
  the 32-bit register reads 2147483649 as -2147483647` (hallazgo 159 de
  v0.45.43). Arreglo en `src/bootloader/stage2.lap:276`:
  `if ((cpuid(0x80000000) as u32) < 0x80000001) { jmp no_long_mode; }`.
  El comentario de arriba se actualizó. No apareció ningún otro error.

## Binarios contra `44cfa71` con v0.45.34

| Archivo | v0.45.34 | v0.45.44 | Diferencia |
|---|---|---|---|
| `boot.bin` | 512 B | 512 B | idéntico |
| `stage2.bin` | 2521 B | 2521 B | 1 byte (offset 1713): `7D` → `73`, `jnl` → `jnc` |
| `kernel.bin` | 878676 B | 878676 B | 1 byte (offset 855225): `F8` → `E8`, `sar rax, cl` → `shr rax, cl` |
| `.bss` | 1071225 B | 1071225 B | igual |
| fin de imagen | `0x5dc0cd` | `0x5dc0cd` | igual |
| `loader.bin` (UEFI) | 7368 B | 7368 B | idéntico |
| `.axe` y `*_img.lap` de usuario | — | — | idénticos (71 archivos de `build/` iguales) |

- `stage2.bin`: la comparación del leaf extendido de CPUID pasa de con signo
  (`jnl`) a sin signo (`jnc`). El AND previo descarta valores con el bit 31 en
  claro, y entre `0x80000000` y `0xFFFFFFFF` los dos órdenes coinciden.
- `kernel.bin`: en `shell.lap:705`, `(pml4[0] >> 12) << 12` con
  `pml4: *u64`. La lectura de un `*u64` es sin signo, así que `>>` pasa a
  `shr`. Solo cambia si el bit 63 de la entrada PML4 está puesto (NX), que el
  kernel no pone en entradas de directorio. `kernel.asm`: esa instrucción y la
  línea `; Generated by Copihue ...`. `loader.asm`: solo la línea de versión.
- `lapageriaos.img`: cambian solo esos dos bytes (offsets 2225 y 859833).

## Pruebas

`make qemu-test` completo en la VM, UEFI incluido: **362 `ok`**, 0 `FAIL`,
0 `SKIP`, salida 0. La primera corrida completa se cortó en
`tests/qemu_burst_test.sh`, caso `cola`: `FAIL: [cola] fdrop +0, esperaba +2
(fast +0 rtos +0 retx +0)`, con otra batería QEMU corriendo en paralelo en la
VM. `qemu_burst_test` repetido solo: 3 de 3 en verde. La batería completa
siguiente: 362 `ok`.
