# PIN28: pin de Copihue v0.45.28 y fin del rodeo de fwait

Rama `pin-v0.45.28`, empezada desde `97379fc` (PR 77 / PIN27: pin de Copihue
v0.45.27) y rebasada sobre `4a9a663` (main, PR 78 / ZONAS-IP).

## Línea base (`97379fc`, pin v0.45.27; tras el rebase, `4a9a663` con ZONAS-IP: `kernel.bin` 715405 B, `.bss` 468648 B, fin `0x521135`, 298 `ok`)

`kernel.bin` 690507 B, `.bss` 468392 B, fin de imagen `0x51aef3` (tope
`0x800000`), `stage2.bin` 2521 B. `make qemu-test`: 286 `ok`.

## Pin v0.45.27 → v0.45.28

`COPIHUE_COMMIT ?= v0.45.28`. `build/copihue` se borró y se creó de cero;
`git -C build/copihue rev-parse HEAD` =
`0979d384be46e1f5e8b991bf7bd313d5e5ef4176` (`Copihue 0.45.28`).

Con el pin solo, antes de tocar `fwait`: `kernel.bin` (690507 B), `stage2.bin`
(2521 B), `boot.bin` y los 26 `.axe` (y sus `--sizes`) son idénticos byte a
byte a los de v0.45.27. Ningún error de compilación.

### El bug AXE2, cerrado

Ejemplo mínimo (sin `.data` ni `.bss`, `--flat 0x400000 --axe2 --sizes`):

| | v0.45.27 | v0.45.28 |
|---|---|---|
| `--sizes` | `text=14 ... text_bytes=4096 image=14 memsize=4096` | `text=14 ... text_bytes=4096 image=4096 memsize=4096` |
| archivo | 46 B | 4128 B |
| cabecera | imagen `0e 00 00 00`, texto `00 10 00 00` | imagen `00 10 00 00`, texto `00 10 00 00` |
| `mkaxe.sh -a` | `mkaxe: n-cc27.axe: texto de 4096 con imagen de 14` | aceptada (1 página) |

`fwait` sin el rodeo (`src/user/fwait.lap` sin `let child: i64 = 0;`):

- v0.45.27: `text=1652 data=0 bss=0 text_bytes=4096 image=1652`, archivo 1684 B.
  `make` se detiene en `mkaxe.sh -a`:
  `mkaxe: build/fwait.axe: texto de 4096 con imagen de 1652`.
- v0.45.28: `text=1652 data=0 bss=0 text_bytes=4096 image=4096 memsize=4096`,
  archivo 4128 B. `mkaxe.sh -a`: `AXE2, 4128 bytes, texto 4096, imagen 4096,
  memoria 4096, 1 paginas`.

### Falla antes y pasa después, en QEMU

Para que el kernel viera la imagen de v0.45.27 hubo que saltarse `mkaxe.sh -a`:
en un worktree aparte (`pin28-before`, desde `97379fc`, compilador v0.45.27,
`fwait` sin el rodeo) se generó `src/kernel/copihue/fwait_img.lap` con un
script de scratch que copia el emisor de `mkaxe.sh` sin validar (comprobado:
con el `fwait` de v0.45.28 da el mismo `.lap` que `mkaxe.sh -a`). `fork plant`
escribe ese `fwait` en el disco y `tests/qemu_fork_test.sh` lo corre:

```
FAIL: getpid por syscall2: rdx no es 0: falta [fwait getpid=1 rdx=0]: exec bad size
...
lapageria> exec fwait
exec bad size
```

Con v0.45.28 y el mismo `fwait` sin rodeo, `tests/qemu_fork_test.sh` pasa
entero: `ok   wait: sin hijos -60, inexistente -62, no hijo -63, pid malo -65,
vivo -61, todos con rdx=-1; wait(-1) da 4 y rdx=7; después -60 con rdx=-1;
getpid rdx=0`.

### Qué se quitó y qué se agregó

- `src/user/fwait.lap`: fuera el global `let child: i64 = 0;` y `child = c;`;
  `syscall2(31, c, 1)` y `line(..., c)` usan la local `c` de `fwait_main`.
- `Makefile`: `chksizes.sh` de `fwait` exige `entry=0x400000 data=0 bss=0
  text_bytes=4096 image=4096 memsize=4096`.
- `tests/mkaxe_test.sh`: `build/fwait.axe` pasa `-a`, es AXE2, imagen = texto =
  4096, 4128 bytes, relleno desde `text=` de `--sizes` hasta la página en cero;
  y el mismo archivo con la imagen puesta en 1652 (la cabecera de v0.45.27)
  sigue rechazado con `texto de 4096 con imagen de 1652`.

### Validación de lo malformado

`mkaxe.sh -a` y `exec_hdr` no cambian: siguen exigiendo `texto <= imagen`.
`tests/mkaxe_test.sh` (texto mayor que la imagen, memoria corta, reservado,
más de 16 páginas, archivo corto) y `exec hdrcheck` en QEMU (`cabeceras AXE2
malas: ... texto > imagen ... rechazados`) pasan. El límite de 16 páginas
cuenta la imagen rellenada, pero el relleno solo completa la última página de
texto, así que no agrega páginas.

`image=` de `--sizes` cambia solo para programas sin datos. Los `chksizes.sh`
que comparan `image=` son `pag2` (8204), `atk2` (4116) y `chk` (4104), todos
con datos, y `fwait`, actualizado.

### `make qemu-test` rebasado

Sobre `4a9a663` (ZONAS-IP), `make qemu-test` completo: **300 `ok`**, ningún
`FAIL` (UEFI incluido). Son los 298 de la base más 2 de `mkaxe_test.sh` sobre
`fwait`. `PASS: qemu_zoneip_test`.

## Tamaños

| | main (`4a9a663`, v0.45.27, con ZONAS-IP) | PIN28 (v0.45.28, sin rodeo) |
|---|---|---|
| `kernel.bin` | 715405 | 715405 |
| `.bss` | 468648 | 468648 |
| fin de imagen | `0x521135` | `0x521135` |
| `stage2.bin` | 2521 | 2521 (idéntico) |
| `fwait.axe` | 4136 (con página de datos) | 4128 (sin datos, texto rellenado a 4096) |

`kernel.bin` mide lo mismo pero no es idéntico: el `fwait` embebido pierde los
8 bytes de datos del rodeo y el contenido de después se corre.

---
# Resumen anterior en main: ZONAS-IP (PR 78)

# ZONAS-IP: una IP por zona y `zone halt` desde el shell con la zona en marcha

Rama `zonas-ip`, desde `7299fbb` (main, PR 76: ZONAS-01 + pin de Copihue
v0.45.26). Pin sin cambios (`COPIHUE_COMMIT ?= v0.45.26`). Modelo
**shared-IP** de Solaris: una sola e1000, varias IP locales, una por zona.

## Paso 0: inventario y línea base

Leídos `docs/zonas.md`, `docs/red.md`, `docs/seguridad.md` (no se tocó),
`zman.lap`, `zone.lap`, `net.lap`, `udp.lap`, `tcp.lap`, `sched.lap`,
`shell.lap`, `src/user/httpd.lap`, `tests/qemu_zones_test.sh` y
`tests/qemu_http_test.sh`. Cómo estaba en `7299fbb`:

- **IP fija 10.0.2.15.** `net_ip` descartaba todo destino que no fuera
  `10.0.2.15` (`net_b4(ip.dip, 10,0,2,15)`); `net_arp` contestaba who-has
  solo por esa IP y `net_send_arp_reply` ponía `spa = 10.0.2.15` a mano.
  `udp_build` y `udp_icmp_build` escribían `sip = 10.0.2.15`; `tcp_seg` y
  `tcp_rst_raw` ponían `tcp_o_sip = 0x0A00020F`, y esa IP entraba en la
  pseudo-cabecera del checksum (`udp_pseudo`, `tcp_pseudo` leen `ip.sip`).
  La entrega era solo por puerto: `udp_sock_port(dport)`,
  `tcp_find(sip, sport, dport)` y `tcp_find_listen(dport)`.
- **La clave `ip` del manifiesto** se reconocía (`zm_key_bit` = 64) y
  `zm_value` devolvía `ZE_IP` (48): `zone fail 48 ip-no-soportada`.
  `qemu_zones_test.sh` lo probaba con `ip=10.0.2.16`.
- **El shell dentro de `zone boot`.** `zm_boot_cmd` armaba el proceso y
  llamaba a `sched_go()`: `save_context(&shell_ctx)` y `resume_frame` del
  proceso; el shell (que no es un proceso) volvía solo por `resume_shell`
  desde el último `exit_current`. Mientras tanto no leía teclas, así que
  `zone halt` desde el shell solo veía zonas paradas (`zone fail 45`); una
  zona en marcha solo se detenía con la syscall 32 desde un programa de la
  global. Hay dos ranuras de proceso (`proc_state[2]`, pilas fijas en
  `proc_stacks`). Un proceso que esperaba en recv/accept sin otro listo
  hacía `sti; hlt` dentro de la syscall.

Línea base (`7299fbb`, en un worktree aparte, `make all` + `make qemu-test`
completo): **286 `ok`, todo en verde** (incluidas `qemu-uefi-test` y
`qemu-uefi-blk-test`, con OVMF de Homebrew). Tamaños: `stage2.bin` 2521 B
(tope 4096), `kernel.bin` 690507 B, `.bss` 468392 B, fin de imagen
`0x51aef3` (tope `0x800000`).

(Una primera corrida de la base en el árbol de trabajo falló en
`qemu_zones_test.sh` porque yo ya había editado ese script mientras corría:
el script se lee al ejecutarse. Por eso la base se volvió a correr entera en
el worktree limpio.)

## Qué se hizo

### 1) IP en el manifiesto (`zman.lap`, `zone.lap`)

- `zm_ip` valida `ip=`: cuatro octetos decimales de 1 a 3 cifras, 0..255,
  **sin ceros a la izquierda** (`010` se rechaza; `0` solo vale), 7 a 15
  bytes, solo cifras y puntos. En orden: **60 `ip-mal-formada`**, **62
  `ip-reservada`** (0/8, 127/8, 224/4, 240/4 con `255.255.255.255`, y
  `10.0.2.2`, la puerta), **61 `ip-duplicada`** (la global `10.0.2.15` o la
  de otra zona viva). Las reservadas tienen código propio: están bien
  escritas y el hecho es otro.
- `zone_ip[8]` guarda la IP; `zm_create` la copia, `zm_clear` la borra en
  `destroy`. `zm_slug` tiene los nombres nuevos.
- **48 retirado**: se quitó `ZE_IP` y su slug; queda un comentario en
  `zone.lap` y la fila 48 de `docs/zonas.md` dice «retirado, no se
  reutiliza». `qemu_zones_test.sh` cambió su borde de `ip` a
  `ip=10.0.2` → 60.
- `zone list` agrega ` ip=<IP o ->` (`zm_list`, `put_ip`). La global sale
  `ip=10.0.2.15`. Se adaptaron 5 líneas exactas de `qemu_zones_test.sh`
  (agregan ` ip=-` o ` ip=10.0.2.15`).
- También **63 `modo-desconocido`** para `zone boot <z> <algo>`.

### 2) Aislamiento de red por zona (`net.lap`, `udp.lap`, `tcp.lap`, `zone.lap`)

- `zone_local_ip(z)`: global → `NET_IP_GLOBAL`; zona con manifiesto → su
  `ip=` o 0 (sin red); zona **sin** manifiesto → la de la global (como
  antes; así siguen verdes las pruebas UDP/TCP/HTTP que usan `zone net`).
- `net_sock_lip(a)`: IP con la que el proceso abre un socket. El argumento de
  `bind` (12) y `listen` (17) lleva el puerto en 0..15 y la IP pedida en
  16..47 (0 = la de mi zona). Orden de resultados: **-101** (`NET_E_NOIP`,
  zona sin IP), -100 (red apagada), -22, **-99** (`NET_E_ADDR`, IP que no es
  la de la zona). No se usó un argumento aparte (`rsi`) porque los
  programas viejos no lo ponen en 0: `syscall(17, PORT)` del compilador
  solo carga `rdi` (`build/copihue/docs/REFERENCE.md`, «syscall()»). Esos
  bits antes daban -22, así que ninguna llamada válida cambia de sentido.
- `connect` (19): zona sin IP → -101 antes de mirar argumentos; si no,
  `tcp_connect_at(..., zl)`.
- UDP: `udp_lip[8]`; `udp_bind_at`, `udp_sock_at(lip, port)` (-98 solo en la
  misma IP), `udp_rx` busca por (IP destino, puerto), `udp_build`/`udp_tx`
  reciben la IP de origen; el ICMP unreachable sale de la IP a la que iba
  el datagrama.
- TCP: `tc_lip[8]`; `tcp_init(..., lip)`, `tcp_find(lip, sip, sport,
  dport)`, `tcp_find_listen(lip, dport)`, `tcp_closed(lip, ...)`,
  `tcp_rst_raw(lip, ...)`, `tcp_seg` con `tcp_o_sip = tc_lip[t]`; el hijo de
  un escuchador hereda su IP (`tcp_passive`). `tcp_listen_at` y
  `tcp_connect_at`; `tcp_do_listen`/`tcp_do_connect` quedan como envoltorios
  con la IP global para las pruebas sin dispositivo.
- Centinelas: -1 negación (máscara), -101 sin IP, -100 red apagada, -99 IP
  ajena, -98 en uso, -22 argumento. Ninguno significa dos cosas.

### 3) ARP por IP de zona (`net.lap`)

- `net_ip_live(v)`: la global siempre, y la `ip=` de una zona **running**.
  `net_arp` contesta who-has si la IP preguntada es local y viva, con
  `spa` = esa IP (`net_send_arp_reply` copia `tpa`). `net_ip` descarta lo
  que no va a una IP local viva (también el ICMP echo; se contesta desde la
  IP preguntada).
- **Decisión: una zona detenida (defined, exited, halted, cpu-stopped) no
  contesta ARP** y lo que llega a su IP se descarta: no tiene procesos que
  atiendan. Documentado en `docs/zonas.md` y `docs/red.md`.

### 4) `zone boot <nombre> bg` y `zone halt` desde el shell (`sched.lap`, `keyboard.lap`, `idt.lap`, `udp.lap`, `tcp.lap`, `zman.lap`, `shell.lap`)

Modo nuevo explícito: `zone boot <nombre>` sin `bg` no cambió (sigue
bloqueando y termina con `zone boot end`; `qemu_zones_test.sh` igual).

- `zm_boot_bg`: arma el programa en la ranura libre (`exec_build`), pasa la
  zona a running (`zm_start`), marca `zone_bg[z]` y prende `bg_on`;
  imprime `zone boot bg <z> pid=<pid>` y vuelve al prompt. Sin ranura: 54.
  `zone boot` sin `bg` con zonas en segundo plano: 54 (necesita las dos).
- El shell sigue sin ser un proceso. `kbd_getc` (desde `read_line`), con
  `bg_on`, llama a `bg_step`: `bg_pick` elige un proceso listo y `bg_run`
  lo reanuda guardando el contexto del shell en `shell_ctx` (como
  `sched_go`, etiqueta `after_bg`).
- Vuelta al shell: (a) `bg_preempt`, desde `irq_timer` después de
  `timer_should_switch`: con una tecla esperando, si el proceso está en
  anillo 3 (o el marco nuevo tras un cambio) o en la tarea ociosa, guarda
  su marco (`proc_ksp`, estado 1) y `bg_shell` → `resume_shell`; dentro de
  una syscall no se lo toca. (b) `udp_recv`/`tcp_sleep`: sin otro listo y
  con `bg_on`, `udp_park`/`tcp_park` con `q = -1` (mismo marco que vuelve a
  ejecutar la syscall, estado 4) y vuelta al shell, en vez de `sti; hlt` en
  la syscall. (c) el último `exit_current`, como siempre.
- `bg_step` duerme con `cli; ... sti; hlt` si no hay nadie listo (no pierde
  la interrupción que despierta a un proceso) y sondea la red si no hay IRQ.
  `udp_tick` corre también con el shell (`irq_timer`, rama `bg_on`).
- `zm_halt_cmd` llama a `zm_halt` con IF en 0 (`irq_save`): la IRQ de red
  toca los sockets que `release_proc` cierra. Procesos retirados, páginas,
  tablas y cupo devueltos, `halted`. Códigos de halt iguales: 30, 50, 45.
- `zm_last_gone` imprime `zone bg end <z> estado=<e> pag=<n>` al irse el
  último proceso de una zona en segundo plano; `bg_check_end` cierra el
  modo con `zone bg fin mem=<libre> antes=<libre>` y `zone leak` si no
  cuadra.
- Con `bg_on`, `run_command` solo deja pasar `bg_cmd_ok` (help, echo, ticks,
  irqs; zone list/ls/halt/boot/cpu/create/destroy; fs cat/ls/stat; net, udp
  y tcp stat). El resto: `shell busy: zonas en segundo plano`.
- Salida: `bg_nl` pone en línea propia lo que escribe una zona (en
  `uline_flush`, `zm_last_gone`, `bg_check_end`) y `shell_reprompt` vuelve a
  mostrar el prompt y lo tecleado (`con_nout` en `console.lap` dice si hubo
  salida).

### Programas de usuario

- `src/user/zred.lap` (nuevo, AXE2, `zone red`): bind/listen/connect con la
  IP de la zona, la misma, una ajena y explícita. texto 1342 B (página de
  4096), datos 33.
- `src/user/httpd.lap`: `sitio()` agrega `<p>sitio: ...</p>` con el archivo
  `sitio` de su raíz, si existe. texto 7113 → 7911 B (de 8192 en 2 páginas:
  quedan 281 bytes antes de una tercera página de texto).

## Qué NO se hizo

- IP exclusiva (una interfaz/MAC/pila por zona).
- Aislamiento de red en zonas **sin** manifiesto: `zone create <n> <p>` +
  `zone net` sigue compartiendo la IP de la global (compatibilidad con las
  pruebas UDP/TCP/HTTP). Solo las zonas con manifiesto tienen IP propia.
- Más de 2 procesos; persistencia de zonas; máscara de red y rutas (todo
  sale a la MAC de la puerta; el kernel no rechaza `10.0.2.0`, `10.0.2.255`
  ni IP fuera de `10.0.2.0/24`).
- Concurrencia real con el shell: los procesos avanzan solo mientras el
  shell espera teclas; un comando del shell los deja quietos.
- Una zona en segundo plano que hace fork y `wait`: no se probó.
- Una zona con cuota de CPU (`cpu=`) en segundo plano: el camino de la
  tarea ociosa está cubierto en `bg_preempt`, pero no se probó.

## Pruebas: qué cubre cada cosa

`tests/qemu_zoneip_test.sh` (en `make qemu-test` después de
`qemu_zones_test.sh`; sola con `make qemu-zoneip-test`). QEMU propio, slirp
con `hostfwd=tcp:127.0.0.1:P-10.0.2.16:80`, `...-10.0.2.17:80` y
`...-10.0.2.18:80`, `filter-dump` y tcpdump. Cada comprobación que falla deja
`FAIL` y sigue; la sección imprime `ok` solo si quedó limpia.

| Línea `ok` | Qué exige |
|---|---|
| `(a) /zonas/r58 es un archivo: ... 58 raiz-error-fs` | `zone fail 58 raiz-error-fs` (el fs no puede crear `/zonas/r58`) |
| `(b) ip: 10.0.2.15 (la global) 61; ... 62; ... 60` | `zone fail 61 ip-duplicada` para `10.0.2.15`; 62 para `0.0.0.0`, `255.255.255.255`, `127.0.0.1`, `224.0.0.1`, `10.0.2.2`; 60 para `10.0.2.256`, `10.0.2`, `10.0.2.16.1`, `010.0.2.16`, `10.0.2.1600000000000`, vacía, `10.0.2.a`, `10..2.16` |
| `(b) ip=10.0.2.16 y 10.0.2.17 aceptadas ...` | `zone created 1 wa defined`; `zone list 1 wa ... prog=httpd ip=10.0.2.16`; la misma IP en `wc`: 61; zona sin ip `ip=-`; global `ip=10.0.2.15` |
| `(a) program es un directorio: 52 ...; 53 ...; 57 ...` | `zone fail 52 programa-ilegible`, `zone fail 53 programa-mal-formado`, `zone fail 57 raiz-existe` |
| `(c) red apagada: ... -100` | `zred b0=-100` y `l0=-100` en `zr` antes de `net up` |
| `(c) zona con IP: ...` | en `zr` (10.0.2.19): `b0=0 b1=-98 b2=-99 b3=-99 b4=1 l0=0 l1=-98 l2=-99 c0=-22` y `zone boot end zr estado=exited pag=0` |
| `(c) zona sin IP: ... -101` | en `zn`: las nueve etiquetas `=-101` |
| `(c) zona con IP sin las syscalls de red ... -1` | en `zd`: `b0`, `b2`, `l0`, `c0` `=-1` |
| `(d) wa (10.0.2.16) y wb (10.0.2.17) con httpd ...` | `zone boot bg wa pid=1`, `zone boot bg wb pid=2`, dos `httpd listen 80`, `zone list ... estado=running ... ip=`; curl a cada puerto 200 con `<p>sitio: zona-wa</p>` / `zona-wb`; el puerto de 10.0.2.18 no contesta; `/estado` en wa `HTTP/1.0 503` con `syscall 7 = -13` |
| `(e) zone halt wa desde el shell con httpd en accept ...` | `zone fail 54 sin-proceso-libre` (con y sin bg), `shell busy: zonas en segundo plano` (exec), `zone bg end wa estado=halted pag=0`, `zone halted wa pag=0`, `zone list 1 wa estado=halted mem=0/32`, wb running y contestando, wa sin contestar, segundo halt `zone fail 45 zona-no-corre`; también `zone fail 63 modo-desconocido` |
| `(e) wa vuelve a arrancar ...` | wa en bg otra vez contesta; halt de wb y de wa; `zone bg fin mem=N antes=N`; sin `zone leak` ni `user killed`; `zone boot zr` (sin bg) vuelve a andar |
| `(f) pcap: ...` | `ARP, Reply 10.0.2.16 is-at` y `10.0.2.17`, ninguno por `10.0.2.18`; `IP 10.0.2.16.80 > 10.0.2.2` y `10.0.2.17.80`, nada desde `10.0.2.18` ni `10.0.2.15.80` |

**54 desde el shell**, **57** y **58** se provocan de verdad (54: dos zonas
en segundo plano ocupan las ranuras; 57: `fs mkdir /zonas/p57` antes de un
manifiesto con `base=`; 58: un archivo donde iría el directorio raíz, así
`fs_mkdir` falla). **52**: `program` nombra un directorio (`fs_read` da un
error que no es -7). **53**: un archivo que no es AXE (`exec_hdr` lo
rechaza). Ninguno necesitó inyectar fallas en el fs.

Las pruebas existentes siguen: `qemu_zones_test.sh` (adaptada: `ip=` en las
líneas de `zone list` y `ip=10.0.2` → 60 en vez de `ip=10.0.2.16` → 48),
`qemu_udp_test.sh`, `qemu_tcp_test.sh`, `qemu_http_test.sh`,
`qemu_fast_test.sh`, `qemu_burst_test.sh` sin cambios.

## Contra el código viejo (`7299fbb`)

`tests/qemu_zoneip_test.sh build/base/build/lapageriaos.img` (worktree en
`7299fbb`): termina en 1, **105 líneas FAIL, 0 `ok`**, última línea
`FAIL: qemu_zoneip_test (92 comprobaciones)`. Las primeras y las de sección:

```
FAIL: 'zone red' debía dar 'zone red plant ok': zone fail 11|
FAIL: 'zone create /m/i1' debía dar 'zone fail 61 ip-duplicada': zone fail 48 ip-no-soportada|
FAIL: 'zone create /m/i7' debía dar 'zone fail 60 ip-mal-formada': zone fail 48 ip-no-soportada|
FAIL: 'zone create /m/wa' debía dar 'zone created 1 wa defined': zone fail 48 ip-no-soportada|
FAIL: zred en zr sin net up: b0=, esperaba -100: zone fail 30 zona-inexistente|
FAIL: 'zone boot wa xx' debía dar 'zone fail 63 modo-desconocido': zone fail 30 zona-inexistente|
FAIL: curl a 10.0.2.16 (wa) no contestó
FAIL: 'exec zred' debía dar 'shell busy: zonas en segundo plano': exec fail 7|
FAIL: pcap: no hay ARP reply por 10.0.2.16: ... ARP, Request who-has 10.0.2.16 tell 10.0.2.2 ... (sin Reply)
FAIL: sección con 14 fallas: (b) ip: 10.0.2.15 (la global) 61; ...
FAIL: sección con 17 fallas: (d) wa (10.0.2.16) y wb (10.0.2.17) con httpd en el 80 a la vez: ...
FAIL: sección con 10 fallas: (e) zone halt wa desde el shell con httpd en accept: ...
FAIL: sección con 4 fallas: (f) pcap: ARP reply del invitado por 10.0.2.16 y 10.0.2.17 ...
FAIL: qemu_zoneip_test (92 comprobaciones)
```

Con el código nuevo pasó en las 4 corridas que se hicieron (3 sueltas y la de
`make qemu-test`): `PASS: qemu_zoneip_test`.

## `make qemu-test` y tamaños

`make all` + `make qemu-test` completo con el código nuevo: **exit 0, 298
`ok`** (286 de la base + 12 de `qemu_zoneip_test.sh`), incluidas
`qemu-uefi-test`, `qemu-uefi-blk-test`, `qemu_cpu_test` (normal e
`-icount shift=4`), `stage2_big_test` y `qemu_bigkernel_test` (BIOS y UEFI).
Las pruebas de red existentes (udp, tcp, http, fast, burst) pasan sin
cambios. Una primera corrida completa se cortó en la prueba nueva por
`Permission denied` (el script no tenía el bit de ejecución; commit
`0237571`); todo lo anterior había pasado igual (237 `ok`).

| | `7299fbb` | ZONAS-IP |
|---|---|---|
| `stage2.bin` (tope 4096) | 2521 B | 2521 B |
| `kernel.bin` | 690507 B | 715405 B (+24898: código nuevo, `zred` embebido, httpd más grande) |
| `.bss` | 468392 B | 468648 B (+256: `zone_ip`, `zone_bg`, `udp_lip`, `tc_lip`) |
| fin de imagen (tope `0x800000`) | `0x51aef3` | `0x521135` |
| `httpd` texto | 7113 B | 7911 B (de 8192) |
| `zred` (nuevo, AXE2) | — | texto 1342 B |

## Pedidos a Copihue

Ninguno. Todo se escribió en Copihue sin `unsafe`, sin asm suelto y sin
parchear el compilador. Las reglas nuevas de v0.45.25/26 no molestaron (no
hay enums nuevos ni direcciones de funciones nuevas; `label after_bg` y
`save_context`/`restore_context` como en `sched_go`).
