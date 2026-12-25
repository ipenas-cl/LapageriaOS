# SMF-01: supervisión y reinicio automático de zonas (estilo Solaris SMF)

Rama `smf-01`, empezada desde `a2e7f80` (main, PR 92: FS-04). Sin push ni PR.
Pin de Copihue sin cambios (`COPIHUE_COMMIT ?= v0.45.44`). Sin Python: kernel
en Copihue, prueba en bash. `kernel.lap` sigue con **62 `import`** (63
archivos fuente, tope 64): ningún `import` ni `*_img.lap` nuevo, ningún
programa de usuario nuevo. El código va en `zman.lap`, `zone.lap`,
`zpersist.lap`, `sched.lap`, `keyboard.lap` y `shell.lap`. Detalle en
`docs/zonas.md` («Supervisión y reinicio (SMF-01)»).

## Qué hay

- **Estado `maintenance`** (`ZS_MAINT` = 6), por `zm_set_st`: cada cambio deja
  `zone-state` (sonda 20). `zm_state_name` lo nombra `maintenance` (el nombre
  de `svcs`).
- **Campos por zona** (`zone.lap`): `zone_rpol` (0 never por defecto, 1
  on-failure, 2 always), `zone_rmax` (max_restarts, 0..64, 3 por defecto),
  `zone_rcnt` (reinicios automáticos seguidos), `zone_lastx` (last_exit, -1 si
  nunca corrió), `zone_hreq` (la detuvo `zone halt`) y `zone_rpend` (reinicio
  pendiente).
- **last_exit**: `release_proc` deja en `zone_rel_code` el `proc_xcode` si el
  proceso salía por `exit_current` o `doom_reap`, y 302 (`EXIT_RETIRED`) si lo
  retiró otro (`proc_kill`). `zm_last_gone` lo anota; 301 (`EXIT_HALT`) si fue
  `zone halt`, 300 si fue `cputot`.
- **Decisión** (`zm_smf_exit`, con la zona todavía running): sin `zone halt`
  manual, `always` u `on-failure` con `last_exit` ≠ 0 piden reinicio; con
  `restarts < max` suma uno, deja la zona `exited` y el reinicio pendiente; si
  no, `maintenance`. Nunca más de `max_restarts` reinicios seguidos: no hay
  bucle infinito. `zone halt` y cpu-stopped nunca reinician.
- **Reinicio desde un punto seguro**: `zm_last_gone` corre con IF en 0 (exit,
  IRQ, retiro) y solo anota. En primer plano, `zm_boot_cmd` vuelve a correr la
  zona (`zm_fg_run`) al volver `sched_go`, dentro del mismo comando. En
  segundo plano, `kbd_getc` llama a `zm_restart_poll` cuando el shell espera
  una tecla: fuera de todo comando y sin candados, toma `LK_FS` y `LK_ZONE`
  como un comando (orden estricto) y arranca con `zm_boot_bg_r`. El PIT
  despierta al shell aunque nadie teclee: el reinicio sale sin interacción.
  Sin deadlock con `sched`: el shell nunca espera a un proceso.
- **Comandos** (solo la zona global, permitidos con zonas en segundo plano):
  `zone policy <n> [never|on-failure|always [max]]`, `zone clear <n>`
  (maintenance → defined, `restarts=0`) y `zone stat <n>`. `zone ls` muestra
  ` restart=<p> restarts=<r>/<m>` en toda zona con manifiesto (después de
  `tot=`, antes de `dquota=`); `zone list`, solo si la zona se aparta de lo de
  siempre: las líneas exactas de las pruebas viejas no cambian.
- **Persistencia**: `restart=` y `max_restarts=` opcionales en
  `/etc/zonas/<n>` (y en el manifiesto de `zone create`), después de `dquota`,
  escritos solo si no son never / 3. Los manifiestos de antes cargan igual y
  una zona sin supervisión se guarda byte a byte como antes.

## Códigos (regla `sshhole`)

| Código | Nombre | Cuándo |
|---|---|---|
| 30 | `zona-inexistente` | `zone policy\|clear\|stat` de un nombre que no es zona |
| 50 | `zona-sin-manifiesto` | la global o una zona sin manifiesto |
| 86 | `politica-invalida` | política que no es never, on-failure ni always (`zone policy`, `restart=`) |
| 87 | `max-restarts-invalido` | max fuera de 0..64, sin cifras, con signo o de más (`zone policy`, `max_restarts=`) |
| 88 | `zona-en-mantenimiento` | `zone boot` (y bg, y -88 en la syscall 32) sobre maintenance |
| 89 | `zona-no-en-mantenimiento` | `zone clear` de una zona que no está en maintenance |
| 51..55, 66 | los de siempre | el reinicio no pudo armar el programa: `zone restart <n> fail <c> ...` y maintenance |

Fuera de la zona global todo `zone ...` sigue siendo `zone denied`.
`last_exit`: 0..255 exit, 256 + vector fallo, 300 cputot, 301 halt, 302
proc_kill: ninguno se cruza.

## `tests/qemu_smf01_test.sh`

`make qemu-smf01-test`, también en `make qemu-test`. **7 `ok`, 0 FAIL.** Dos
arranques sobre el mismo disco. Programas existentes: falla (#PF de anillo 3,
last_exit 270), hola y zpget (exit 0), gasta (no termina).

0. Bordes: 30, 50, 86, 87 (65, `x`, `-1`, de más), 89; por defecto never 0/3.
1. f (falla), on-failure 2: `zone boot f` corre 3 veces, 2 `zone restart`, y
   queda `maintenance` con `restarts=2/2` y `last_exit=270` en `zone stat`,
   `zone ls` y `zone list`; `zone-state` `0>1 1>2 2>3 3>2 2>3 3>2 2>6`.
2. `zone boot f` (y `bg`) 88; `zone clear f` → defined `restarts=0`; otra vez
   89; inexistente 30. b (falla), on-failure 1 en segundo plano: se reinicia
   sola sin teclear y queda en maintenance, sin fuga de memoria.
3. p (zpget) y h (hola), exit 0 con on-failure: sin reinicio, `last_exit=0`.
4. g (gasta), always 5 en segundo plano: `zone halt g` → halted, `halt=1`,
   `last_exit=301`, ningún reinicio (`zone-state` `0>1 1>2 2>4`).
5. `zone save` p y f: `restart=on-failure` y `max_restarts=2` tras `autoboot`;
   a mano: sin las claves carga, `restart=sometimes` 86, `max_restarts=99` 87,
   fuera de orden 73.
6. Tras reiniciar QEMU: p y f con on-failure 2, old con never 3; `zone boot f`
   vuelve a dar 2 reinicios y maintenance.

**Contra la base:** con la imagen de `a2e7f80` la prueba falla en el primer
borde (`'zone policy nada on-failure' debía dar 'zone fail 30
zona-inexistente': zone fail 11`), salida 1 (`/tmp/smf01-base-check.log`).

## Batería

`make all && make qemu-test` (OVMF de Homebrew, UEFI incluido): **400 `ok`,
0 `FAIL`, 0 `SKIP`**, salida 0; 7 de ellos son de `qemu_smf01_test.sh`.

Fue la cuarta corrida. Las tres anteriores se cortaron en pruebas de
temporización, con el host cargado por otro QEMU ajeno: `qemu_tcp_test`
(`peak=5`, dos veces; luego 3 de 3 sola y en el prefijo de la batería) y
`qemu_shellpreempt_test` (una tecla perdida por `sendkey` en (b), y el
retiro de (e1) antes de tomar el candado). Comparación alternada de
`qemu_shellpreempt_test`, 5 rondas: la base `a2e7f80` falló 3 de 5 (también
`fs cat /s/k2 durante (b)`) y `smf-01` 1 de 5. No es una regresión de SMF-01.

## Tamaños

`make all`, Copihue v0.45.44.

| | `a2e7f80` | `smf-01` |
|---|---|---|
| `stage2.bin` | 2521 B | 2521 B (tope 4096) |
| `kernel.bin` | 900096 B, 1758 sectores | 909077 B, 1776 sectores (tope 8192) |
| `.bss` | 1071617 B | 1072001 B |
| fin de imagen | `0x5e1601` | `0x5e3a96` (tope `0x800000`) |

`grep -c '^import ' src/kernel/copihue/kernel.lap` = 62.

## Arreglo de CI: fin real de la imagen (`stage2_big_test`)

La CI de la rama (run 51739703199) pasó
414 `ok`, pero falló en `tests/stage2_big_test.sh` con «la memoria en 0x610000
no coincide con el archivo». La etapa 2 no tenía nada que ver.

- **Causa:** el fin de imagen se calculaba como `kernel.bin` + la suma de los
  `res*` de la `.bss` (en `make`, `stage2_big_test.sh` y
  `qemu_bigkernel_test.sh`). `nasm -f bin` empieza la `.bss`
  (`section .bss align=4096`) en el borde de 4 KiB que sigue a
  `.text` + `.data` (`0x4FA253` → `0x4FB000`), y el `align 4096, resb 1` de
  `kstk_area` también rellena. El mapa de nasm (`[map all]`) da
  `__bss_end` = `0xFFFFFFFF80610EE8`, y la suma daba `0x60FE94`. La parte 1
  comparaba desde `0x610000`. Al volcar la memoria, los 3816 bytes de
  `0x610000..0x610EE7` (`cmp -l`: todos en 0, porque es la `.bss` que limpia
  `_start`) diferían del relleno aleatorio, y todo lo demás coincidía. En
  `5237a0a` el fin real es `0x60DD68` (la suma daba `0x60DA6C`): quedaba
  664 B bajo `0x610000` por suerte.
- **Arreglo:** `scripts/kimage_end.sh kernel.bin kernel.asm` imprime el
  inicio y el fin reales de la `.bss` con las alineaciones de nasm. Ante una
  línea de `.bss` que no sabe medir falla, en vez de subestimar. Lo usan los
  tres: `make` imprime `bss 1138408 at 0x4fb000, image end 0x610ee8`;
  `stage2_big_test.sh` compara desde `0x620000` (30 trozos de 64 KiB, y las
  partes 2 y 3 siguen igual); en `qemu_bigkernel_test.sh` las tolerancias
  de 8 KiB pasan a ser igualdades con el `nx map` del kernel en ejecución
  (BIOS y UEFI: `bss 0x806d8000..0x807edee8`, exacto).
- **Batería:** `make qemu-test` (UEFI incluido) **425 `ok`, 0 `FAIL`,
  0 `SKIP`**, salida 0, a la primera.

| `smf-01` actual | |
|---|---|
| `stage2.bin` | 2521 B |
| `kernel.bin` | 1024595 B, 2002 sectores |
| `.bss` | 1138408 B desde `0x4FB000` (la suma de `res*` da 1137729) |
| fin de imagen | `0x610EE8` (antes se informaba `0x60FE94`; tope `0x800000`) |

## Qué queda fuera

- Sin dependencias entre zonas, métodos propios de arranque o parada, ni
  espera entre reinicios (el reinicio es en el próximo punto seguro).
- `restarts` no se olvida con el tiempo: cuenta desde el último arranque
  manual o `zone clear`.
- Una zona con varios procesos se evalúa con el código del último que se va.
- Un reinicio pedido por una zona que arrancó la syscall 32 en primer plano
  corre en segundo plano (desde el shell).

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
