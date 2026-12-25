# Trazas (OB-01, DTRACE-01, DTRACE-02) e historial y top (OBS-02)

Veintiuna sondas estáticas, un anillo fijo de 1024 registros en memoria con
filtros que actúan **antes de grabar**, un interruptor maestro, agregaciones en
vivo (conteos por sonda y por zona, matriz sonda/zona, syscalls por zona e
histograma log2 de latencia de syscalls), el comando `trace` del shell, dos
syscalls (23 y 24) que solo la zona global puede usar y un programa de usuario,
`traza`. No hay asignación en el camino de la sonda y no se agregó `asm()`.

DTRACE-01 es la primera etapa de una observabilidad al estilo de DTrace sobre
lo que ya hacía OB-01: el mismo anillo (más grande), las mismas sondas (una
más) y las mismas syscalls (con operaciones nuevas). No hay un segundo anillo
ni otro juego de syscalls. DTRACE-02 agrega las agregaciones (ver
«Agregaciones en vivo»), también sin syscalls nuevas: dos operaciones más de
la 23.

## Modelo

```
  sonda (llamador)                     trace_hit_z (trace.lap)
  if (tr_en[id] != 0) ──► toma el anillo (cli) ──► ¿pasa el filtro? ──no──► filtered++
        │                       │                        │ sí
        │ apagada: nada más     │ ya tomado: nested++    ▼
        ▼                       ▼                 escribe el registro s en s & 1023
                                                  total++; lleno: dropped++
```

- **Elegir** una sonda (`trace on <sonda>`) y el **interruptor maestro**
  (`trace on` / `trace off`) se combinan en un solo indicador por sonda,
  `tr_en[id]` = maestro y elegida. El llamador mira solo ese entero: con la
  sonda apagada (o el maestro apagado) el costo es una comparación y no se
  llama a nada. El maestro arranca prendido y ninguna sonda elegida: nada se
  graba hasta elegir una (lo mismo que en OB-01, donde `trace on <sonda>`
  grababa enseguida). Con el maestro apagado, elegir sondas no graba; `trace
  on` las arma todas juntas.
- El **filtro** (zona, pid, tipos de evento) se aplica en el kernel, con el
  anillo tomado, antes de escribir. Un evento que no pasa no ocupa lugar en el
  anillo y suma `filtered`.
- El anillo se escribe y se lee siempre tomado (IRQ apagadas, `irq_save` /
  `irq_restore`): el lector nunca ve un registro a medio escribir.

## Sondas

Cada una se elige sola. El contador por sonda sube cuando el evento entra al
anillo (no si lo descarta el filtro).

| Id | Nombre | Dónde | pid / z | a | b |
|---|---|---|---|---|---|
| 0 | `sys-enter` | entrada de `sys_user` | el proceso | número de syscall | primer argumento (rdi) |
| 1 | `sys-exit` | vuelta de `sys_user` | el proceso | número de syscall | resultado (rax) |
| 2 | `switch` | cambio de contexto: `switch_to` (cesión, PIT, cuota) y shell ↔ proceso con zonas en segundo plano (`bg_enter`, `bg_leave`) | el que **sale** (pid 0, zona 0 = el shell) | pid que **entra** (0 = el shell) | zona que **entra** |
| 3 | `pf` | `#PF`, también los de copia en escritura (COW-01, antes de resolverlos) | | CR2 | código de error |
| 4 | `pit` | IRQ0, un evento por tick | | tick | 0 |
| 5 | `pg-alloc` | página entregada (también el marco de una copia COW) | | dirección física | 0 |
| 6 | `pg-free` | página devuelta al pool (COW-01: solo cuando suelta la última referencia; un marco que sigue compartido no da `pg-free`) | | dirección física | 0 |
| 7 | `blk-read` | lectura de bloque | | bloque | código |
| 8 | `blk-write` | escritura de bloque | | bloque | código |
| 9 | `net-rx` | descriptor de recepción listo | | largo | error |
| 10 | `net-tx` | paquete entregado al e1000 | | largo | estado |
| 11 | `irq-kbd` | IRQ1 | | scancode (make; break = make + 128) | 0 |
| 12 | `irq-net` | IRQ del e1000 con ICR ≠ 0 | | ICR | 0 |
| 13 | `udp-rx` | datagrama puesto en la cola de un socket | | puerto destino | largo de la carga |
| 14 | `udp-tx` | datagrama entregado al e1000 | | puerto destino | largo de la carga |
| 15 | `tcp-state` | cada cambio de estado de un TCB | | índice del TCB | `(viejo << 8) \| nuevo` |
| 16 | `tcp-retx` | retransmisión (timer o rápida) | | índice del TCB | reintentos del TCB |
| 17 | `tcp-rst` | RST enviado (a = 0) o recibido (a = 1) | | 0 / 1 | puerto del par |
| 18 | `zone-switch` | `syscall 9` que cambia la zona del proceso; `switch_to` entre procesos de zonas distintas; y la salida de un proceso con el otro vivo en otra zona (pid = el que sale) | | zona vieja | zona nueva |
| 19 | `zone-deny` | acceso denegado por la zona | | número de syscall (o 3 = ruta) | 1 máscara, 2 escape, 4 proceso de otra zona, 5 trazador (23/24 fuera de la global), 6 cuota de disco (syscall 6 que devuelve -122, ZONA-QUOTA-01) o `mem_stat` (syscall 35 fuera de la global, COW-01), errno si es ruta |
| 20 | `zone-state` | cambio de estado de una zona con manifiesto (`zone_st`, `zman.lap`) | quien lo causó (ver abajo); z = la zona que cambia | estado viejo | estado nuevo |

Estados de `zone-state` (los `ZS_*` de `zone.lap`): 0 sin manifiesto, 1
defined, 2 running, 3 exited, 4 halted, 5 cpu-stopped, 6 maintenance (SMF-01).
Las transiciones son `create` (0 → 1), `boot` (1, 3, 4 o 5 → 2; también el
reinicio automático 3 → 2), `exited` (2 → 3, se fue el último proceso),
`halt` (2 → 4, o 3 → 4 si cancela un reinicio pendiente), `cpu-stopped`
(2 → 5), `maintenance` (2 → 6 con los reinicios agotados, o 3 → 6 si el
reinicio no pudo armar el programa), `zone clear` (6 → 1) y `destroy` (→ 0).
Un reinicio automático deja pid 0 (lo hace el shell). El pid es
el del proceso que llamó (la syscall 32 desde la global) o 0 si fue el shell;
en `exited`, el del último proceso de la zona; en `cpu-stopped` siempre 0 (lo
decide el PIT, no el proceso que estaba corriendo). Las zonas sin manifiesto
(`zone create <nombre> <páginas>`) no tienen estado y no dejan `zone-state`.

Estados de TCP en `tcp-state`: 0 libre, 1 LISTEN, 2 SYN_SENT, 3 SYN_RCVD,
4 ESTABLISHED, 5 FIN_WAIT_1, 6 FIN_WAIT_2, 7 CLOSE_WAIT, 8 CLOSING,
9 LAST_ACK, 10 TIME_WAIT, 11 cerrado por error.

`yield` y `exit` no vuelven al epílogo del syscall, así que queda la entrada
y no la salida; tampoco un `exec` que sale bien ni un `wait` que duerme. `pit`
es el reloj de muestreo. En el shell, o en una IRQ entre dos `exec`, el pid y
la zona del registro son 0.

`switch` queda en cada cambio de contexto del planificador entre dos procesos
(`switch_to`: cesión, PIT, cuota de CPU) y, con zonas en segundo plano, en
cada paso del shell a un proceso y de un proceso al shell (`bg_enter`,
`bg_leave`, que recibe el pid y la zona del que sale porque, si sale por
`exit`, su ranura ya se liberó). No dejan `switch`: la salida de un proceso
que le pasa la CPU a otro (`exit_current`, como en OB-01: deja `zone-switch`
si cambia la zona, `sys-enter` 5 y `zone-state`), ni el comienzo y el final de
una corrida en primer plano (`sched_go`, `resume_shell`).

## Anillo y contadores

`TR_RING` = 1024 registros (potencia de 2), en la `.bss`. Cada uno es un
struct de siete `i64` (56 bytes, `trace_layout` lo chequea): tick, id de
sonda, pid, zona, dos argumentos y la marca de ciclos. El registro número `s`
(desde el último `clear`) va en la ranura `s & 1023`. El tick es el contador
`ticks` del PIT (100 Hz).

Costo: 1024 × 56 = 57344 bytes de `.bss` (antes 64 × 56 = 3584; la copia de
trabajo `tr_show` bajó de 3584 a 1792 bytes), contra los 4 MiB de la región de
la imagen: sobre `e585e50` la `.bss` pasa de 998521 a 1050673 bytes y el fin
de imagen de `0x5b2d44` a `0x5c6a66` (ver RESUMEN.md); quedan más de 2 MiB
libres. 1024
alcanza para una corrida entera de un programa chico con entrada y salida de
cada syscall (dtz en una zona deja unos 80 registros, `traza ls` unos 800) y
para 10 s de `pit`; 4096 costaría 224 KiB sin que ninguna prueba lo necesite,
y un `trace dump` completo de 4096 líneas por la consola serie ya es lento.

Contadores, cada uno con un solo significado (`trace stat`, syscall 23 op 8):

| Nombre | Qué cuenta |
|---|---|
| `rec` (`tr_total`) | registros grabados (entraron al anillo) desde el último `clear` |
| `dropped` (`tr_dropped`) | registros pisados por desborde: el anillo estaba lleno y uno nuevo pisó al más viejo. Siempre `rec - used` |
| `nested` (`tr_nested`) | eventos perdidos por anidamiento: el anillo ya estaba tomado (una `#PF` en medio de un registro) o la pila de flags (cuatro niveles) llena. No se escribieron |
| `filtered` (`tr_filtered`) | eventos de sondas prendidas que el filtro descartó antes de grabar |
| `used` (`tr_used`) | registros en el anillo, `min(rec, 1024)` |

`dropped` y `nested` van separados: uno es un registro que existió y se pisó,
el otro un evento que nunca se escribió. El `lost` de OB-01 (en `trace count`,
`trace ls`, `trace dump` y `traza`) es ahora `dropped`: antes sumaba también
los anidados.

La marca de ciclos es `rdtsc()` (Copihue v0.42.5), leído dentro del anillo ya
tomado, después de los demás campos. El tick tiene resolución de 10 ms; la
marca ordena eventos del mismo tick. No es una hora: la frecuencia del TSC
depende de la máquina (QEMU entrega el reloj virtual) y no se calibró.

El registro guarda los flags con `irq_save()` (RFLAGS y `cli`) y los devuelve
con `irq_restore(f)`. No hace `sti()` a ciegas: el syscall entra con IF en 0 y
el PIT también. No hay ciclo de espera.

Con el shell apropiable de SHELL-PREEMPT (`lock.lap`, docs/zonas.md
«Candados y shell apropiable») el anillo no es uno de los candados que
duermen (`LK_FS`, `LK_ZONE`, `LK_CON`): es una sección corta con IF = 0, como
el PMM o el planificador. Nadie lo tiene tomado con IF = 1, así que el PIT no
puede sacar a quien lo tiene y ningún cambio de contexto ocurre con el anillo
tomado; quien lo encuentra tomado (solo una excepción dentro de un registro)
no espera, suma `nested`. `trace_dump` copia con el anillo tomado e imprime
con el anillo libre, así que `putc` (que toma `LK_CON` por línea) nunca corre
con el anillo tomado. Los comandos `trace` y `traza` no están en `bg_cmd_ok`:
con zonas en segundo plano dan `shell busy` y el shell solo los corre sin
procesos vivos (o con `sched_go`, que suelta sus candados). Las syscalls 23 y
24 corren enteras con IF = 0 y toman `LK_CON` al entrar (`lk_sys_enter`,
antes de `zone_gate`, que después da -70 a toda zona que no sea la global). Las sondas `switch` de
`bg_leave` también se graban cuando una syscall espera un candado del shell
(`lk_park`) o un proceso muere con el shell tomando candados (`user_doom`).

## Filtros

Tres filtros, cada uno con su bandera: zona (0..7, una zona creada), pid
(≥ 0; 0 son los eventos del shell y del kernel fuera de un proceso) y máscara
de sondas. **Sin filtro** es la bandera en 0, no un valor especial: `trace
filter zone 0` filtra la zona global y `trace filter pid 0` el shell, y los dos
se distinguen de `zone=-` / `pid=-`. Un evento pasa si cumple todos los filtros
puestos. Se cambian con el anillo tomado (una sonda nunca ve la bandera sin su
valor).

El filtro de tipos y las sondas elegidas son cosas distintas: una sonda no
elegida no llega a mirar el filtro (costo cero), y una elegida que el filtro de
tipos no deja pasar cuenta en `filtered`. El filtro se quita entero con
`trace filter off`; las sondas se eligen una por una.

El filtro no cambia con `trace clear` ni con `trace off`.

## Comando `trace` del shell

`trace` es un comando del kernel y no un proceso: sus consultas no dejan
eventos.

```
trace ls                 sondas: id, nombre, elegida (on/off), contador; y `trace lost <dropped>`
trace on                 prende el interruptor maestro (con las sondas elegidas)
trace off                lo apaga
trace on <sonda>         elige una sonda (con el maestro prendido, graba enseguida)
trace off <sonda>        la deja
trace clear              vacía el anillo y los contadores (rec, dropped, nested, filtered, por sonda);
                         NO toca las agregaciones
trace agg                agregaciones: por sonda, por zona, (sonda, zona), (syscall, zona)
trace agg hist           histograma log2 de la latencia de syscalls (ciclos de rdtsc)
trace agg clear          vacía las agregaciones; NO toca el anillo ni sus contadores
trace stat               una línea con el estado
trace filter             muestra el filtro
trace filter off         quita los tres filtros
trace filter zone <n>    solo eventos de la zona n
trace filter pid <n>     solo eventos del pid n
trace filter ev <sonda,sonda,...>   solo esos tipos (sin espacios)
trace dump               todo lo que hay, del más viejo al más nuevo
trace dump <n>           los últimos n
trace count              contador por sonda
trace plant              escribe los programas traza, dtz y dag en el disco
```

`trace stat`:

```
trace stat on rec=118 dropped=0 nested=0 filtered=0 used=118/1024 zone=- pid=- ev=-
trace stat off rec=2140 dropped=1116 nested=0 filtered=0 used=1024/1024 zone=1 pid=- ev=sys-exit,zone-state
```

`trace filter` y cada `trace filter ...` que sale bien imprimen
`trace filter zone=<n|-> pid=<n|-> ev=<lista|->`.

`trace dump`:

```
trace begin
t <tick> <sonda> pid <pid> a <a> b <b> z <zona> c <tsc>
...
trace end n <cuántos> lost <dropped>
```

Para `sys-enter` y `sys-exit`, `a` es el número de syscall y `b` el primer
argumento o el retorno (rax); para el resto, la tabla de arriba. El dump copia
de a 32 registros con el anillo tomado e imprime con el anillo libre: las
sondas siguen grabando mientras imprime (conviene `trace off` antes). Si el
desborde pisó registros que faltaba imprimir, los salta y lo dice
(`trace dump skipped <k>`); si alguien vació el anillo, `trace dump cleared`.

Errores del comando (no cambian nada), `trace fail <código> <nombre>`:

| Código | Nombre | Cuándo |
|---|---|---|
| -22 | `argumento` | `trace dump 0`, negativo o no numérico; `trace filter pid` negativo o no numérico; `trace filter zone` no numérico; lista de sondas vacía, con un elemento vacío o con algo después; `trace filter <otra cosa>` |
| -71 | `zona-inexistente` | `trace filter zone` fuera de 0..7 (incluido negativo) o de una zona sin crear |
| -72 | `sonda-inexistente` | un nombre de la lista que no es una sonda |
| -16 | `ocupado` | el anillo estaba tomado (no pasa desde el shell salvo un error del kernel) |

`trace agg <otra cosa>` o con algo después (`trace agg hist x`, `trace agg
clear x`) es `trace fail -22 argumento`.

## Agregaciones en vivo (DTRACE-02)

Tablas fijas en la `.bss` (sin asignación), escritas dentro de `trace_hit_z`
con el anillo tomado: el mismo `trace_lock` rápido y sin espera que el anillo.
Solo cuentan los eventos **que se grabaron**: sonda elegida, maestro prendido
y filtro pasado. Lo que el filtro descarta (`filtered`) o se pierde por
anidamiento (`nested`) no suma. Con `trace off`, nada se mueve. Un registro
pisado por desborde (`dropped`) sí quedó contado: las agregaciones no tienen
tope, el anillo sí.

| Tabla | Tamaño | Qué cuenta |
|---|---|---|
| `agg_probe[sonda]` | 21 | eventos grabados por sonda |
| `agg_zone[zona]` | 8 | eventos grabados por zona |
| `agg_pz[sonda * 8 + zona]` | 21 × 8 | matriz (sonda, zona) |
| `agg_sysz[nr * 8 + zona]` | 65 × 8 | `sys-enter` por (syscall, zona); la fila 64 (`other`) junta nr < 0 y nr ≥ 64 |
| `agg_zbad` | 1 | eventos con zona fuera de 0..7 (no van a ninguna tabla por zona) |
| `agg_hist[cubo]` | 24 | latencia de syscalls, ver abajo |

**Histograma de latencia.** Por ranura de proceso (`cur_i`, 8 ranuras), cada
`sys-enter` grabado guarda la marca de ciclos (`rdtsc`, la misma del
registro), el pid, el número de syscall y la generación, y pone la bandera
`agg_pv[ranura] = 1`. Nunca se usa `tsc == 0` como «no hay pendiente»: la
bandera es explícita. Un `sys-exit` grabado con la bandera en 1, el mismo pid,
el mismo nr y la misma generación suma `delta = tsc(salida) - tsc(entrada)` al
cubo log2 y baja la bandera; si no hay pareja suma `unmatched`. La generación
sube al cambiar sondas, maestro o filtro y en `trace agg clear`: una entrada de
antes del cambio no se empareja con una salida de después. Cubo 0 = [0, 2),
cubo b = [2^b, 2^(b+1)) para b = 1..22, cubo 23 = [8388608, inf). `min` y `max`
solo valen con `n > 0` (la cuenta es la bandera). Un delta negativo (no debería
pasar con un solo CPU) cuenta en `neg`, no en un cubo. `exit` (5) y `yield` (4)
no tienen `sys-exit`: su entrada queda pendiente y la pisa la próxima.

Respeto de filtros: con `trace filter ev sys-exit` no se graba ningún
`sys-enter`, así que no hay pares: `n=0` y `unmatched` = los `sys-exit`. Con un
filtro de zona o de pid, el histograma es el de los pares de esa zona o pid.

**Qué vacía qué.** `trace clear` (y la 23 op 2) vacía **solo el anillo** y sus
contadores (`rec`, `dropped`, `nested`, `filtered`, el contador por sonda de
`trace ls`/`trace count`); las agregaciones siguen. `trace agg clear` (y la 23
op 10) vacía **solo las agregaciones** y las entradas pendientes; el anillo y
`trace stat` quedan iguales.

`trace agg` (foto coherente: las tablas se copian con el anillo tomado y se
imprimen con el anillo libre):

```
trace agg begin
agg probe <sonda> <n>           21 líneas, en orden de id
agg zone <z> <n>                8 líneas, 0..7
agg pz <sonda> <z> <n>          (sonda, zona) con n > 0
agg sys <nr|other> <z> <n>      (syscall, zona) con n > 0: sys-enter de nr en la zona z
trace agg end probes=<suma> zones=<suma> zbad=<n>
```

`trace agg hist`:

```
trace agg hist n=<n> sum=<s> min=<m|-> max=<M|-> unmatched=<u> neg=<g>
hist 0 [0,2) <n>
hist 1 [2,4) <n>
...
hist 22 [4194304,8388608) <n>
hist 23 [8388608,inf) <n>
trace agg hist end
```

Una corrida de `dag` en una zona (`tests/qemu_dtrace2_test.sh`, (b)) dejó
`trace agg hist n=34 sum=4282000 min=0 max=2134000 unmatched=0 neg=0`.

Sin datos: `trace agg hist n=0 sum=0 min=- max=- unmatched=0 neg=0`. En QEMU
con TCG la marca de ciclos avanza de a saltos, por eso hay deltas de 0 y
múltiplos de 1000.

`trace dump <n>` con n mayor que los que hay (por enorme que sea: más de 12
cifras se toma como 10^12) da todos. `trace on <sonda>` con una sonda que no
existe sigue diciendo `trace bad probe` (OB-01), y un subcomando desconocido
`trace bad cmd`.

## Syscalls (anillo 3): solo la zona global

La 23 y la 24 son de la zona global. `zone_gate` (`zone.lap`) las niega a
cualquier otra zona **antes** de mirar la máscara, con un código propio,
`TRACE_E_DENIED` (-70), y deja `zone-deny` con `b` = 5 (y suma `niega` de la
zona). Da igual que la zona tenga la 23 o la 24 en su máscara: un manifiesto
ya no las puede pedir (`syscalls=23` es `zone fail 49 syscall-no-permitida`) y
`zone trace` ya no existe.

-70 no se usa para otra cosa: es distinto de `-1` (syscall fuera de la máscara
de una zona), de `-22` (argumento), `-14` (puntero), `-16` (ocupado), de los
inexistentes del trazador (-71, -72) y de todos los códigos de zonas (30..67 y
-13/-42), fork (-39..-44), exec (-50..-58), wait (-60..-65) y red (-99/-101).

**Cambio de semántica respecto de OB-01.** Antes una zona con `zone trace`
podía leer los eventos de su propia zona con la 24, y preguntar con la 23 cuántas
sondas hay y sus nombres (op 4 y 5); lo demás se negaba con `-1`, el mismo
valor que una syscall fuera de la máscara. Ahora una zona no lee nada, ni sus
propios eventos, y la negación tiene su código. El trazador ve todo el sistema
(otras zonas, el shell, el kernel); delegar una vista acotada a una zona queda
para después (ver «Qué queda fuera»).

Las dos validan los punteros de usuario antes de tocarlos (`uptr_range_ok`):
el buffer tiene que caer en las páginas de escritura del proceso. Copian a
anillo 3 solo registros del anillo (los siete campos), nunca otra memoria del
kernel.

`23 trace_ctl(op, a, b)`

| op | Qué hace | Devuelve |
|---|---|---|
| 0 | elige (`b` ≠ 0) o deja (`b` = 0) la sonda `a` (255 = todas) | 0 |
| 1 | lee la sonda `a` | `(contador << 1) \| elegida` |
| 2 | vacía el anillo y los contadores | 0 |
| 3 | estado del anillo | `usados \| (dropped << 16)` (antes `<< 8`: 1024 no cabe en 8 bits) |
| 4 | cuántas sondas | 21 |
| 5 | nombre de la sonda `a` en el buffer `b` (16 bytes, escritura) | largo |
| 6 | interruptor maestro: `a` = 1 prende, 0 apaga | 0 |
| 7 | filtro: `a` = 0 quita todos, 1 zona `b`, 2 pid `b`, 3 máscara de sondas `b` | 0 |
| 8 | campo `a` del estado: 0 maestro, 1 rec, 2 dropped, 3 nested, 4 filtered, 5 usados, 6 capacidad, 7 sondas elegidas (máscara), 8 banderas de filtro (1 zona, 2 pid, 4 sondas), 9 zona, 10 pid, 11 máscara | valor |
| 9 | DTRACE-02: una celda de las agregaciones, clase `a`, índice `b` (tabla de abajo) | cuenta (≥ 0) |
| 10 | DTRACE-02: vacía las agregaciones (no el anillo) | 0 |

Clases de la op 9:

| `a` | `b` | Devuelve | Error |
|---|---|---|---|
| 0 | sonda 0..20 | `agg_probe[b]` | -72 fuera de rango (incluido negativo) |
| 1 | zona 0..7 | `agg_zone[b]` | -71 fuera de rango (incluido negativo) |
| 2 | `(sonda << 8) \| zona` | celda (sonda, zona) | -72 sonda ≥ 21, -71 zona ≥ 8, -22 `b` negativo |
| 3 | `(nr << 8) \| zona`, nr 0..64 (64 = las demás) | `sys-enter` de nr en la zona | -22 nr > 64 o `b` negativo, -71 zona ≥ 8 |
| 4 | cubo 0..23 | `agg_hist[b]` | -22 |
| 5 | 0 n, 1 sum, 2 min, 3 max, 4 unmatched, 5 neg, 6 cubos (24), 7 zbad | valor | -22 fuera de 0..7; min y max con `n = 0`: -73 `TRACE_E_EMPTY` |

Otra clase es -22. Una cuenta nunca es negativa, así que no se confunde con un
error; «sin datos» (-73) es un código propio, no un 0.

`24 trace_read(buf, max, sel)`: copia a `buf` hasta `max` (1..32) registros,
los más nuevos que pasan el selector `sel`, del más viejo al más nuevo. Son 7
`i64` por registro: tick, sonda, pid, zona, a, b, tsc. Devuelve cuántos. `sel`
es un filtro **al leer** (el del kernel ya actuó al grabar): bits 0..7 = sonda
+ 1, bits 8..15 = zona + 1, bits 16..39 = pid + 1; un campo en 0 no filtra.

Errores de las dos:

| Código | Cuándo |
|---|---|
| -70 `TRACE_E_DENIED` | la llama una zona que no es la global (negación), también en las ops 9 y 10 |
| -73 `TRACE_E_EMPTY` | op 9 clase 5, min o max con el histograma vacío (sin datos) |
| -72 `TRACE_E_NOPROBE` | sonda fuera de 0..20 (op 0, 1, 5; máscara con bits de más o negativa en op 7; sonda del selector mayor que 21 en la 24) |
| -71 `TRACE_E_NOZONE` | zona fuera de 0..7 o sin crear (op 7 tipo 1); zona del selector mayor que 8 en la 24 |
| -22 | argumento: op desconocida, maestro que no es 0 o 1, campo de estado fuera de 0..11, tipo de filtro fuera de 0..3, pid negativo, máscara 0, `max` fuera de 1..32, `sel` negativo o con bits sobre el 39 |
| -14 | puntero fuera del rango permitido (kernel, MMIO, página de código al escribir, cruzando el final de la pila, no canónico, nulo) |
| -16 | anillo tomado |

Error, negación e inexistente son resultados distintos; ninguno cambia el
estado del trazador.

## `traza` (programa de anillo 3)

`traza` corre el programa `src/user/traza.lap` (3927 bytes de 4080, sin
cadenas) en la zona global. El shell arma una petición de 8 bytes en el archivo
`tzq` y el programa la lee con la syscall 7. Hace falta `fs format` y `trace
plant` antes (`traza`, `dtz` y `tzq` quedan en la raíz). No conoce el maestro,
el filtro ni `trace stat` (no hay lugar en el AXE1): eso es del shell.

```
traza ls                        sondas: id, nombre, on/off, contador
traza count                     contador por sonda y `lost` (dropped)
traza on  <sonda|all>
traza off <sonda|all>
traza dump [ev=<sonda>] [zone=<n>] [pid=<n>] [n=<k>]    k = 1..32, por defecto 16
traza clear
traza ptr                       punteros y argumentos malos: «ptr ok»
traza zone <n>                  pasa el proceso a la zona n y pide la syscall 23: «traza zone 0 deny -70»
```

Los formatos son los de `trace`.

## `dtz` (programa de prueba)

`src/user/dtz.lap` (AXE2 del compilador; `trace plant` lo escribe). En la zona
global (`exec dtz`) prueba los bordes de la 23 y la 24 y que ninguno cambie el
estado: `dtz g ok`. En una zona (un manifiesto con `program=dtz` y
`syscalls=1,3,5`) hace una secuencia fija (getpid, 23 y 24 que tienen que dar
-70, con su búfer intacto, y `exit(42)`): `dtz z <pid> 11111111` y `dtz z ok`.
`tests/qemu_dtrace_test.sh` compara eso con lo que quedó en el anillo.

## `dag` (programa de prueba, DTRACE-02)

`src/user/dag.lap` (AXE2 del compilador; `trace plant` lo escribe). En una
zona (un manifiesto con `program=dag` y `syscalls=1,3,5`) llama la 23 op 9 con
cada clase y la op 10: las siete tienen que dar -70, `dag z <pid> 1111111` y
`dag z ok`, y las agregaciones no se vacían. En la zona global (`exec dag`, con
el maestro apagado para que sus syscalls no muevan las cuentas) prueba los
bordes de las ops 9 y 10 (-22, -71, -72, -73), imprime su foto `dag g agg
<suma por sonda> <suma por zona> <n> <suma de cubos>` (la prueba la compara
con `trace agg`), vacía con op 10 y comprueba todo en 0: `dag g ok`.

## Costo de una sonda apagada

Se midió antes de OB-01, con 11 sondas, en QEMU 8.2.2, con el PIT a 100 Hz.
Ocho millones de veces el chequeo `tr_en[4] != 0` tardaron 6 o 7 ticks contra
4 del mismo lazo sin el chequeo: del orden de 3 ns por chequeo. El tick mide
10 ms: el número no es más fino que eso. DTRACE-01 no cambió el chequeo (sigue
siendo un `i64` por sonda; el maestro está adentro) y no se volvió a medir.

## Historial y `top` (OBS-02)

Dos herramientas del shell para mirar el sistema en vivo sin trazas: el
historial de comandos y una instantánea compacta de zonas y procesos. Todo
el código va en `keyboard.lap`, `shell.lap` y `pmm.lap` (ningún `import` ni
`*_img.lap` nuevo). Prueba: `tests/qemu_obs02_test.sh`.

### Flechas en el teclado PS/2

Las teclas extendidas del set 1 llegan como `0xE0` y un segundo byte.
`kbd_on_scancode` deja `kbd_ext = 1` con `0xE0` y, en el byte siguiente,
traduce solo dos:

| Scancodes | Tecla | Código en la cola |
|---|---|---|
| `E0 48` | flecha arriba | `KBD_UP` = `0x81` |
| `E0 50` | flecha abajo | `KBD_DOWN` = `0x82` |

Son códigos internos fuera de ASCII (nunca los produce `kbd_translate`) y solo
los entiende `read_line`; cualquier otro byte `>= 0x80` que llegue a la línea
se descarta. Los break (`E0 C8`, `E0 D0`), las demás teclas extendidas y el
shift falso (`E0 2A` / `E0 AA`) se descartan como antes, sin tocar
`kbd_shift`. `0xE1` (Pausa) deja `kbd_ext = 2` y su byte siguiente también se
descarta, igual que antes. Las flechas cuentan en `kbd_chars` y, si la cola
está llena, en `kbd_lost`, como cualquier tecla.

### Historial

- Anillo fijo en la `.bss`: 16 líneas de hasta 79 bytes (el largo máximo de
  `line`), `hist_buf[1280]` y `hist_len[16]`; sin memoria dinámica. Con el
  anillo lleno se pisa la más vieja.
- `shell_run` guarda la línea antes de correrla si no está vacía (ni es solo
  espacios) y no es igual a la inmediatamente anterior. Los comandos de
  `rep` no se guardan (solo la línea `rep ...`).
- En `read_line`, flecha arriba reemplaza la línea (en pantalla, con
  retrocesos, y en el búfer) por la entrada anterior; en la más vieja se queda.
  Flecha abajo va a la siguiente; desde la más nueva, o sin haber subido,
  deja la línea vacía. Enter corre lo que haya quedado.
- Solo el shell toca el historial: no lleva candado y sirve con zonas en
  segundo plano (`bg_cmd_ok`).

```
history                 history <n> <línea>, de la más vieja (1) a la más nueva
                        (la última es el mismo history); sin entradas: history vacio
history clear           history clear ok (vacía el anillo)
history <otra cosa>     history fail 1 subcomando-desconocido (uso: history [clear])
history clear <algo>    history fail 2 sobra-argumento (uso: history [clear])
uptime                  uptime <s>.<cc>s ticks=<ticks>   (PIT a 100 Hz)
uptime <algo>           uptime fail 1 sobra-argumento (uso: uptime)
```

Ningún error toca el historial.

### `top`

```
top ticks=2204 up=22.04s marcos=31443/31456 zonas=2 activas=1 procesos=1
 ZONA NOMBRE           ESTADO      PROCS  PAG/CUOTA DQUOTA
    0 global           global          0    0/32768      -
    1 g1               running         1       7/16     50
  PID ZONA ESTADO       TICKS
    1    1 listo           49
```

- Resumen: ticks del PIT y tiempo desde el arranque, marcos libres del PMM /
  marcos que maneja (`pmm_total`, los libres al terminar `pmm_init`), zonas
  vivas, zonas `running` y procesos vivos (ranuras con estado distinto de
  libre, como `ps`).
- Una fila por zona viva: id, nombre, estado (los de `zone list`), procesos,
  páginas usadas / cuota de memoria (`-` sin tope) y cuota de disco en
  bloques (`-` sin cuota, ZONA-QUOTA-01).
- Una fila por proceso vivo: pid, zona, estado (los de `ps`) y ticks que
  corrió; sin procesos, `    (sin procesos)`.
- `top <algo>`: `top fail 1 sobra-argumento (uso: top)`, sin imprimir nada más.

Candados: `top` toma `LK_ZONE` (`cmd_locks`), como `ps` y `zone list`, así
que la tabla de zonas no cambia debajo. Lo que sigue moviéndose con los
procesos corriendo (ticks, marcos libres, páginas de cada zona, estado y
ticks de cada proceso) se copia de una vez con IF = 0 (`irq_save`) a tablas
propias de la `.bss` y después se imprime: las tres partes son del mismo
instante. No lee el fs (la cuota de disco está en la tabla de zonas), así
que no toma `LK_FS`; la consola (`LK_CON`) la toma `putc` por línea, después
de `LK_ZONE`, en el orden de siempre. Con zonas en segundo plano entra en
`bg_cmd_ok`; la prueba corre `rep 30 top;history;ps` con una zona gastando
CPU y `lock` queda libre con `bug=0 viejos=0 desorden=0`.

## Pruebas

| Prueba | Qué |
|---|---|
| `tests/qemu_dtrace_test.sh` (`make qemu-dtrace-test`, también en `make qemu-test`) | DTRACE-01: estado inicial, un programa en una zona con sus syscalls, pid, zona y retornos reales, switch, zone-state (create, boot, exited, halt, cpu-stopped, destroy), filtros por zona, tipo y pid antes de grabar, desborde (`dropped`, 1024 completas y en orden), bordes del comando y de las syscalls, negación desde una zona |
| `tests/qemu_dtrace2_test.sh` (`make qemu-dtrace2-test`, también en `make qemu-test`) | DTRACE-02: agregaciones vacías al arrancar; `trace agg` = el anillo celda por celda (sonda, zona, sonda/zona, syscall/zona) y `trace agg hist` = el histograma que sale de emparejar el dump, cubo por cubo; `trace clear` no vacía las agregaciones y `trace agg clear` no vacía el anillo; maestro apagado y filtros de zona, pid y sonda; ops 9 y 10 con -70 desde una zona y sus bordes en la global; ráfaga de entrada por PS/2 sin caracteres perdidos y desborde de la cola contado (`kbd_lost`) |
| `tests/qemu_obs02_test.sh` (`make qemu-obs02-test`, también en `make qemu-test`) | OBS-02: `history` y `history clear`, sin duplicado consecutivo; `sendkey up` y `sendkey down` por el monitor (re-ejecutar, subir hasta la más vieja, bajar a la línea vacía), anillo de 16; errores de `history`, `top` y `uptime`; `top` sin zonas y con una zona en segundo plano (ticks que suben, `rep 30 top;history;ps` sin `shell busy` ni deadlock) |
| `tests/qemu_trace_test.sh` | OB-01: `traza` contra los contadores propios del kernel (syscalls, filtros al leer, teclado, anillo, rdtsc, UDP, TCP, zonas) |
| `tests/qemu_shell_test.sh` | líneas `trace counters`, `trace syscall`, `trace off`, `trace overflow` |
| `tests/qemu_zswitch_test.sh` | `switch` y `zone-switch` con dos procesos de zonas distintas (`zone pair`) |
| `tests/qemu_iso_test.sh` | la 23 y la 24 negadas con -70 desde dos zonas, permitidas a la global |

## Qué queda fuera

- Predicados y acciones al estilo D (`/pid == 3/ { ... }`), agregaciones con
  claves arbitrarias (`@[execname] = count()`), variables, especulaciones: el
  filtro es una conjunción fija de zona, pid y tipo, y las agregaciones de
  DTRACE-02 son tablas fijas (sonda, zona, syscall y un `quantize()` de la
  latencia de syscalls). No hay histograma por zona ni por syscall, ni
  agregaciones por pid.
- Sondas dinámicas (fbt, pid): solo hay sondas estáticas compiladas en el kernel.
- Lectura delegada: una zona no puede ver ni sus propios eventos. Una vista por
  zona (el filtro de zona forzado, sin poder cambiar el estado) sería un permiso
  aparte, no la negación de hoy.
- Varios consumidores: hay un solo filtro y un solo anillo para todo el sistema.
- Argumentos de más (rsi, rdx...) en `sys-enter`, marcas de tiempo calibradas y
  un `switch` en la salida de un proceso.
- `traza` no maneja el maestro, el filtro ni el estado (el AXE1 ya está casi
  lleno); el shell sí, y la syscall 23 también.
