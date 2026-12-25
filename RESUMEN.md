# ZONA-NET-01: IP exclusiva por zona y aislamiento de la red

Rama `zona-net-01`, desde `6a709f4` (main, PR 86: COW-01). Sin push ni PR. Pin
de Copihue sin cambios (v0.45.44). Detalle en `docs/zonas.md`, «IP exclusiva
con zone ip», y `docs/red.md`, «IP exclusiva por zona (ZONA-NET-01)».

## Paso 0: inventario (cómo estaba en `6a709f4`)

- **Zonas** (`zone.lap`, `zman.lap`): `zone_ip[8]` y la clave `ip=` del
  manifiesto (`zm_ip`: 60 mal formada, 62 reservada, 61 duplicada, con
  `zm_ipskip` para no contar la propia). `zone_local_ip` daba la IP de la
  global a toda zona sin manifiesto (`zone_st == 0`) aunque tuviera
  `zone_ip`, y `zone_ip` a las con manifiesto. No había comando para cambiar la
  IP de una zona ya creada.
- **Red** (`net.lap`): `net_ip_live` = la global, o `zone_ip` de una zona con
  manifiesto `running` (ARP y entrada); `net_sock_lip` ata `bind`/`listen` a la
  IP de la zona del proceso (-99 otra, -101 sin IP). El eco ICMP y el
  port-unreachable salen de la IP a la que iba el paquete.
- **UDP/TCP** (`udp.lap`, `tcp.lap`): entrega por (IP destino, puerto) y por
  (IP destino, puerto, par); lo que sale lleva la IP del socket (`udp_lip`,
  `tc_lip`). El único hueco: un socket abierto por un proceso de la global que
  después pasa a una zona con IP propia (syscall 9) seguía recibiendo y
  mandando con `10.0.2.15`. Y los TCB huérfanos (TIME_WAIT) de una IP que una
  zona deja quedaban vivos para la siguiente dueña.
- **Persistencia** (`zpersist.lap`): `ip=<A.B.C.D|->` obligatoria en
  `/etc/zonas/<nombre>`.
- **Shell** (`shell.lap`, `lock.lap`): `cmd_locks` y `bg_cmd_ok` por
  subcomando; `LKB_ZONE | LKB_NET` para lo que toca zonas y sockets.

## Qué se hizo

1. **`zone ip <nombre> [a.b.c.d|off]`** (`zm_ip_cmd`): mostrar (`ip=` y
   `local=`), poner o quitar la IP exclusiva de una zona existente, con o sin
   manifiesto. `zm_ip` para el valor. Códigos: 30 zona inexistente, 85 la
   global (nuevo), 63 argumento de más, 84 zona en marcha (nuevo: running o
   con procesos), 60, 62, 61. Bajo `LK_ZONE | LK_NET`, con IF en 0 al escribir
   `zone_ip`, y permitido con zonas en segundo plano.
2. **`zone_local_ip`**: la IP exclusiva manda siempre; sin ella, todo igual que
   antes. **`net_ip_live`**: una zona sin manifiesto con IP está viva si existe
   y tiene las syscalls de red; una con manifiesto, solo `running` (la regla de
   `qemu_zoneip_test.sh` sigue: `halted` no contesta ARP).
3. **`net_sock_zone_ok`**: segundo candado en `udp_rx`, `tcp_rx_main`
   (conexión y escuchador) y `send` de UDP y TCP (-99): el socket tiene que ser
   de la zona dueña de su IP. Cierra el hueco de la syscall 9. Contador `net ip
   drop=`.
4. **`zone_ip_set` / `tcp_drop_lip`**: al dejar una IP se sueltan los TCB
   huérfanos atados a ella (también en `zone destroy`).
5. **Visibilidad**: `zone ip`, `zone list`, `zone ls` (` ip=` al final, solo
   con IP exclusiva: las líneas de siempre no cambian), `zone show` y `net stat`
   (`net ip ... viva=`).
6. **Persistencia**: `zone save` escribe `ip=`; `zp_parse` acepta un manifiesto
   guardado sin línea `ip=` (carga sin IP).
7. **Prueba**: `src/user/zeco.lap` (eco UDP etiquetado, `zone eco`, en
   `user_imgs.lap`), `udp kbind|kq|kclose` (socket del kernel en la global) y
   `tests/qemu_zonanet01_test.sh` (`make qemu-zonanet01-test`, en `make
   qemu-test`).

## Decisiones

- 84 y 85 en vez de 81..83: -80..-83 ya son de `mem_stat` y los códigos de zona
  viajan con signo menos por la syscall 32; ningún centinela vale dos cosas.
- La zona en marcha se rechaza (84) en vez de cambiar la IP en caliente: sus
  sockets están atados a la IP vieja y no hay forma limpia de moverlos.
- Las zonas sin manifiesto con IP no tienen estados: viven mientras existan con
  `zone net`, como la global. Su IP no se guarda (`zone save` es solo de zonas
  con manifiesto, 50).
- La global escucha con un socket del kernel porque con zonas en segundo plano
  el shell no arma procesos (`shell busy`).
- `socat` manda un datagrama vacío al cerrar la entrada; la prueba usa
  `shut-none` para que cada pregunta sea un solo datagrama.

## Tamaños

Copihue v0.45.44, `make all`.

| | `6a709f4` | ZONA-NET-01 |
|---|---|---|
| `stage2.bin` | 2521 B | 2521 B (tope 4096) |
| `kernel.bin` | 998935 B, 1952 sectores | 1015723 B, 1984 sectores (tope 8192) |
| `.bss` | 1137345 B | 1137345 B (sin cambio) |
| fin de imagen | `0x6098d8` | `0x60da6c` (tope `0x800000`) |
| `zeco` (AXE2) | — | 4163 B, texto 4096, 2 páginas |

## Verificación contra la base

`tests/qemu_zonanet01_test.sh` contra la imagen de `6a709f4` compilada en un
worktree temporal (`build/wt-base`, borrado después): **falla**, salida 1,
`FAIL: qemu_zonanet01_test (99 comprobaciones)`, 0 `ok` (la base no tiene `zone
ip`, `zone eco` ni `udp kbind`: `zone fail 11`, `udp fail arg`). Log completo en
`docs/zonanet01-vs-base-6a709f4.log`. En `zona-net-01`: **pasa**, 10 `ok`,
`PASS: qemu_zonanet01_test`.

## Batería

`make qemu-test` completo (UEFI incluido): **418 `ok`, 0 `FAIL`, 0 `SKIP`**,
salida 0. Las apariciones de «FAIL» dentro de líneas `ok` son las que la prueba
de UEFI espera a propósito. `qemu_zoneip_test`, `qemu_zpersist_test`,
`qemu_zquota_test`, `qemu_red04_test` y las demás pasan sin cambios; la nueva,
`PASS: qemu_zonanet01_test` (`docs/zonanet01-vs-zona-net-01.log`).

El eco ICMP desde la IP de la zona se verificó leyendo el código
(`net_send_echo_reply` intercambia origen y destino): slirp no reenvía ICMP del
anfitrión al invitado, así que no hay prueba de ping a una IP de zona.

## Pedidos a Copihue

Ninguno: v0.45.44 compiló todo sin cambios; `docs/PEDIDOS_COPIHUE.md` sin
cambios.
