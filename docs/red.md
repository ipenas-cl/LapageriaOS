# Red mínima

El dispositivo es el e1000 de QEMU, el 82540EM (`8086:100e`; también
se acepta `8086:100f`). No es virtio-net.

virtio-net legacy pide la cola available/used, el header de 10 bytes
y la negociación de features. El e1000 se programa con registros MMIO
y descriptores de 16 bytes que están en el manual de Intel. Para esta
etapa eso alcanza, y se puede revisar en un volcado. Desde RD-01 la
recepción va por interrupción (ver «Interrupciones»). En el arranque la
máscara del PIC sigue en `0xFC` (solo el PIT y el teclado); solo `net`
abre la línea del e1000.

## PCI

Mecanismo 1: `outl` a `0xCF8`, `inl` de `0xCFC`. Se recorre el bus 0.
El BAR0 es memoria de 32 bits y 128 KiB. Se apaga el decode, se mide
el BAR, y se reescribe en `0x10000000`.

Esa dirección está sobre los 128 MiB de RAM y dentro del primer GiB.
El PDPT del arranque solo tiene presente la entrada 0, y `map_page` no
crea un PDPT nuevo. `0x10000000` sí entra en ese GiB: una tabla de
páginas cubre los 32 marcos. Los bits de la PTE son presente, escritura,
PWT y PCD (`0x1B`), sin bit de usuario.

Después se prenden memoria y bus master en el comando PCI (el byte de
estado se escribe en 0 para no borrarlo). INTx queda habilitado (bit 10
en 0); el chip no emite nada mientras IMS esté en 0.

## Anillos

32 descriptores de recepción (RD-01b; eran 8) y 8 de transmisión, más
un buffer de envío. Los de recepción son 32 buffers de 2048 bytes, dos
por página, de 16 páginas. Cada página sale de `alloc_low_page`. Se
rechaza la página si no está alineada a 4 KiB, si pasa de 4 GiB, o si
no cae en la identidad de 2 MiB (ahí la CPU puede escribirla). El alto
del descriptor de 64 bits queda en 0. `RDLEN` es 512 y `TDLEN` 128,
ambos múltiplos de 128. `RDT` parte en 31: el chip no deja que la
cabeza alcance a la cola, así que caben 31 tramas sin atender.
`net_rx_drain` recorre hasta 64 descriptores por llamada (dos vueltas),
para no dejar listos sin que nadie vuelva a levantar la interrupción.

El descriptor es un `packed struct` de 16 bytes (`sizeof(RxD)` y
`sizeof(TxD)`). La trama también: `EthHdr` mide 14, `ArpPkt` 42 e
`IpPkt` 34. Los campos de más de un byte van en dos `u8`, en orden
de red: un `u16` nativo los guardaría al revés. `net_layout` exige
esos `sizeof` y `offsetof`. El buffer DMA sigue siendo el mismo.

## Protocolos

La IP de la zona global es `10.0.2.15`; desde ZONAS-IP cada zona con
manifiesto y `ip=` suma la suya (ver «IP locales (ZONAS-IP)»). La puerta de
la red de usuario es `10.0.2.2`.

- ARP who-has para una IP local viva se contesta, con esa IP de origen. El
  comando también pregunta por la puerta.
- IPv4 lleva checksum de cabecera. Se tira el fragmento y el checksum
  malo. Lo que no va a una IP local viva se descarta.
- ICMP echo request a una IP local viva se contesta (desde esa IP). El
  comando manda un echo a la puerta (id `0x4242`, seq 1, datos `ATOM`) y
  espera el reply.

UDP está en «UDP» y TCP en «TCP». Nada de esto escucha en el arranque:
`net` prende el chip y al salir apaga `RCTL` y `TCTL`; `net up` lo deja
prendido y `net down` lo apaga.

El largo que manda el paquete no es el tope. El tope es el largo del
descriptor (o el de la prueba), y no puede pasar de 2048. Si el total
IPv4 no cabe ahí, o es menor que la cabecera, la trama se descarta y
se sigue.

QEMU, al escribir `RCTL`, deja de recibir durante un segundo de reloj
virtual y encola lo que llega. `net` espera 120 ticks (el PIT va a
100 Hz) antes de mandar el ARP. Las esperas usan `hlt` y tienen tope:
si no hay respuesta, se imprime el fallo y vuelve el prompt.

## Interrupciones

La línea sale del registro PCI `0x3C` que dejó el firmware (en QEMU 11
con SeaBIOS fue la IRQ 11). Se acepta 1..15 salvo 2. `net_irq_setup`:

- pone la puerta `32 + línea` en `irq_net` (la IDT ya tenía 48 puertas);
- abre esa línea en el PIC (para IRQ 8..15 también la cascada, IRQ 2);
- programa `ITR = 0`, limpia `ICR` y escribe `IMS = 0xD4`
  (RXT0, RXO, RXDMT0, LSC).

`irq_net` lee `ICR` (eso baja la línea), vacía el anillo con
`net_rx_drain` y manda EOI al final. ARP, ICMP y UDP se procesan ahí
mismo. Para contestar (ARP reply, echo reply) usa `net_tx`, que ahora
**gira sobre DD en vez de dormir con `hlt`**: dentro de la interrupción
y en una syscall IF está en 0 y un `hlt` no vuelve. Con IRQ armada los
`net_wait_flag` del shell no sondean: duermen en `hlt` y despiertan por
la interrupción. Si la línea no sirve, `net` lo dice (`net irq fail
line`) y vuelve al sondeo con IF apagado (`net_poll`).

Dos cosas que importan:

- **El BAR no está en el PML4 de un proceso.** `0x10000000` está mapeado
  solo en las tablas base (CR3 `0x1000`); un proceso de anillo 3 tiene
  PML4 privado. La interrupción o la syscall `send` con ese CR3 daban
  `#PF` (`cr2=0x100000c0`, el registro `ICR`; lo encontró la prueba).
  `net_cr3_in` / `net_cr3_out` cambian a `0x1000` mientras se toca el
  chip y restauran. La mitad alta, la identidad baja con los buffers
  DMA y las pilas existen en ambos.
- **Un solo buffer de envío.** Lo comparten la interrupción y el hilo.
  El hilo del shell manda con IF apagado (`net_*_locked`); las syscalls
  ya corren con IF en 0 (`SFMASK = 0x200`).

Contadores (`net stat`): `irqs` (entradas con causa en `ICR`), `isr`
(tramas atendidas por la interrupción) y `poll` (por sondeo). `net` imprime
`net irq ok` solo si `isr >= 2`, `poll == 0` e `irqs >= 1`, es decir, si
el ARP reply y el echo reply los atendió la interrupción.

## UDP

Código en `udp.lap`. Tabla de 8 sockets; cada uno con cola de hasta 64
datagramas de hasta 512 bytes, sacados de un pool compartido de 96 slots
(48 KiB; si se agota cuenta como `full`; con 8 colas de 64 la `.bss`
pasaba de `0x480000` y rompía `stage2_big_test`). No hay fragmentos: se
tiran. Un proceso
tiene hasta 4 sockets (fd 0..3, en el orden en que los abre) y se cierran
solos cuando el proceso muere (`release_proc`; desde RED-05 un socket heredado por fork se cierra con la última referencia, ver «Sockets heredados en fork»). Cada socket está atado a
(IP local, puerto): la IP es la de la zona del proceso (`10.0.2.15` en la
global; ver «IP locales (ZONAS-IP)»). Hay dos ranuras de proceso (`exec2 a
b` los corre a la vez).

Recepción (`udp_rx`, desde `net_ip` con la cabecera IP validada): el
largo UDP tiene que ser igual al total IP menos la cabecera; el checksum,
si no es 0, se verifica con la pseudo-cabecera (0 significa «sin
checksum», que IPv4 permite y slirp usa). Malformado: se descarta
(`bad`). Sin socket en ese puerto: `nosock` y un ICMP port-unreachable.
Cola llena: `full` (el datagrama se descarta y se cuenta).

ICMP port-unreachable (`udp_icmp_build`, `udp_unreach`): tipo 3, código
3, desde la IP local a la que iba el datagrama (`10.0.2.15` en la global) a
quien mandó, a su MAC de origen, con la cabecera IP
original y los primeros 8 bytes del UDP; checksums IP e ICMP calculados.
No se contesta a un origen `0.0.0.0` ni `255.255.255.255`, ni con el chip
apagado. Tope de 20 por ventana de 100 ticks; lo que pasa del tope se
cuenta en `unrdrop`. Solo se contesta después de validar largo y checksum
del UDP: un datagrama malo no genera ICMP.

Envío (`udp_build`): Ethernet + IPv4 (DF, TTL 64, id creciente) + UDP con
checksum calculado; un resultado 0 se manda como `0xFFFF`. El destino
Ethernet es siempre la MAC de la puerta, aprendida por el ARP de
`net up`; no hay otra tabla ARP. Sin eso, `-113`; sin `net up`, `-100`.

Syscalls (en la máscara de zona solo si se agregan; ver `zonas.md`):

La ABI cambió en RD-01b: `syscall fn sys_user` recibe ahora 5 argumentos
(`rdi rsi rdx r10 r8`) y el fd va primero.

| Nº | Llamada | Resultado |
|---|---|---|
| 12 | `bind(puerto)` | el fd (0..3); `-22` puerto fuera de 1..65535; `-98` en uso; `-24` sin fd o sin socket libre; `-100` red apagada |
| 13 | `send(fd, buf, largo, dst)` | 0; `-9` fd malo; `-14` puntero; `-22` largo o puerto; `-99` la IP del socket no es la de la zona del proceso (ZONA-NET-01); `-100`, `-113`, `-5` |
| 14 | `recv(fd, buf, max, src, plazo)` | largo (recortado a `max`); `-11` nada y plazo 0; `-110` venció el plazo; `-9`; `-14`; `-22`; `-99` (RED-05) la IP del socket no es la de la zona del proceso |
| 15 | `close(fd)` | 0; `-9`. RED-05: quita la referencia de ese fd; el socket se cierra con la última (ver «Sockets heredados en fork») |
| 16 | `ticks()` | ticks del PIT, para plazos |

`dst` y `src` son un i64: `(ip << 16) | puerto`, con la IP como entero
`0x0A000202` para `10.0.2.2`. `src` puede ser 0. `plazo` va en ticks
(100 por segundo): 0 no espera; 1..6000 duerme hasta ese plazo; fuera de
ese rango, `-22` (no hay espera infinita: el shell queda parado mientras
corre un proceso).

recv bloqueante: si no hay datagrama, el proceso queda en estado 4 con su
plazo absoluto y el planificador corre al otro. Lo pasa a listo (estado
1) `udp_rx` cuando llega un datagrama **a ese socket** (`woke`), o
`udp_tick` desde el PIT cuando vence el plazo (`wtmo`); el PIT lo reparte
en el siguiente tick. Para dormir, `udp_park` reescribe el marco de
retorno: `rip` apunta a la instrucción `syscall` (RIP - 2), `rax = 14`,
los argumentos vuelven a `rdi rsi rdx r10 r8` y `rbp` es el del usuario.
Al despertar la syscall se ejecuta de nuevo con los mismos argumentos y
decide con lo que haya: entrega, vuelve a dormir o devuelve `-110`. Si no
hay otro proceso listo, duerme dentro de la propia syscall (`sti; hlt;
cli`) hasta la próxima interrupción. Si un proceso termina mientras el
otro duerme, `exit_current` lo cuenta como vivo (`other_alive`) y le da la
CPU. `yield` ahora también conserva `rbp`.

Punteros de usuario (`udp_uptr_ok`): el rango entero tiene que caer en
las páginas del propio proceso: desde `0x400000` para leer y desde
`0x401000` para escribir (la página de código es de solo lectura) hasta
`0x402000` o hasta donde llegó con la syscall 8, y nunca más de
`0x500000`. Una dirección del kernel, negativa, del MMIO, baja o que
cruce el final da `-14` y el kernel no la toca. Se valida todo antes de
copiar o transmitir.

Zonas: las syscalls 12..16 no están en la máscara de una zona nueva.
Reciben `-1` y suman `niega`. `zone net nombre` (solo desde la zona 0)
las agrega.

Comandos: `net up`, `net down`, `net stat`, `net hold N`, `udp test`,
`udp plant` (escribe `udpeco`, `udpdos` y `udpwait`, de `src/user/`),
`udp stat`, `exec2 a b`.

`udp stat` imprime `rx bad nosock full tx unr unrdrop blk woke wtmo tmo`:
`blk` es cuántas llamadas de recv se durmieron, `woke` las que despertó
una llegada, `wtmo` las que despertó el plazo en el PIT y `tmo` las que
devolvieron `-110`. `net stat` agrega `net ring 32 rxo R mpc M`: `rxo` son
las interrupciones de desborde del chip y `mpc` su contador de tramas
perdidas por falta de descriptor (se acumula; el registro se borra al
leerlo).
RED-04: y una tercera línea, `net live arp A arpok A2 ping P pingok P2`, con los
`net arp` y `net ping` en vivo enviados y contestados.

`net hold N` apaga las interrupciones del chip (IMC) N ticks para que una
ráfaga llene el anillo sin que nadie lo vacíe, y después cuenta los
descriptores listos (`ring`), las tramas sacadas (`drained`) y `mpc`.

Programas de anillo 3 (`src/user/`), sin cadenas: cada mensaje va por la
syscall 1, de a 8 bytes (`say8`):

- `udpeco`: puerto 7777, punteros malos (`udp ptr denied`), recv de hasta
  5 s y eco (`udp echo ok`).
- `udpdos`: dos sockets, 7781 (fd 0) y 7782 (fd 1), eco por cada uno
  (`udp dos echo ok`).
- `udpwait`: puertos 7790 y 7791. Plazo de 50 ticks (`udp timeout ok`),
  duerme hasta que llega «despierta» (`udp wake ok`) y cuenta una ráfaga
  de 64 datagramas en orden mientras duerme en el otro socket
  (`udp burst n=64`, `udp burst ok`).

Límites conocidos: sin fragmentación, sin multicast, sin más vecino que la
puerta, IP fija, dos ranuras de proceso (8 sockets en total), sin `select`
(un recv espera un solo socket) y sin espera infinita.

## TCP

Código en `tcp.lap` (RD-02; endurecido en RD-03, ver «TCP endurecido»). Ocho
bloques de control (TCB; eran seis) con 4 KiB de
envío y 4 KiB de recepción cada uno (64 KiB de `.bss`), compartidos por
todos los procesos y por los huérfanos que quedan cerrando. Los estados son
los de RFC 793: 1 LISTEN, 2 SYN_SENT, 3 SYN_RCVD, 4 ESTABLISHED, 5..9
FIN_WAIT_1, FIN_WAIT_2, CLOSE_WAIT, CLOSING, LAST_ACK, 10 TIME_WAIT, y un 11
propio: conexión muerta por error cuyo fd sigue existiendo para devolver el
error (`-104` reset, `-111` rechazada, `-110` agotó los reintentos).

**Qué hace.**

- Handshake de 3 vías activo (`connect`) y pasivo (`listen` + `accept`,
  hasta 3 hijos pendientes por escuchador; con la cola llena el SYN se
  descarta y el cliente reintenta; un SYN sin TCB libre recibe RST|ACK, ver
  «TCP endurecido»).
- ISN aleatorio: xorshift64 sembrado con la MAC que se vuelve a mezclar en
  cada llamada con `rdtsc()` (Copihue v0.42.5), los ticks y el número de
  conexión. **No es criptográfico**: en una máquina virtual la entropía es
  poca, y `qemu64` no tiene `rdrand`.
- Aritmética de secuencia de 32 bits con vuelta (`tcp_sub`).
- Ventana: se anuncia `4096 - bytes sin leer` en cada segmento; el envío
  respeta la ventana del par. Si el par la cierra con datos pendientes, un
  timer de sondeo manda 1 byte con el mismo backoff.
- ACK inmediato por cada segmento con datos o FIN. Lo repetido se descarta
  y se contesta con un ACK (contador `dup`); lo adelantado va a la cola
  fuera de orden (RD-03).
- Retransmisión con timer: el PIT llama a `tcp_tick` en cada tick (con o sin
  procesos). RTO inicial 50 ticks, se duplica hasta 400; al vencer se
  vuelve a mandar desde lo no confirmado (go-back-N); 8 intentos (6 para
  SYN y SYN|ACK) y se abandona con RST y `-110` (`giveup`). Desde RD-03 el RTO
  sale del RTT medido (ver «TCP endurecido»).
- Cierre FIN en ambos sentidos. `close` manda el FIN después de los datos
  pendientes y el socket queda huérfano hasta que termina: el que cierra
  primero pasa por FIN_WAIT_1/2 y TIME_WAIT (200 ticks; el estándar pide 2
  MSL, aquí se acortó), el otro por CLOSE_WAIT y LAST_ACK. Cerrar con datos
  sin leer manda RST y libera. Datos que llegan a un huérfano también
  reciben RST. FIN_WAIT_2 de un huérfano vence a los 1000 ticks.
- RST: un segmento a un puerto sin socket recibe RST (`seq = ack` si traía
  ACK; si no, `seq 0` y `ack = seq + largo` con ACK), salvo que sea un RST;
  tope de 20 por ventana de 100 ticks (`rstdrop`). Un RST en SYN_SENT da
  `-111`; en otro estado sincronizado, `-104` (solo si su número de
  secuencia es exactamente el esperado).
- Checksum con pseudo-cabecera verificado siempre (malo: `bad`, se
  descarta). Opción MSS en los SYN (anuncia 1460; se respeta la del par,
  tope 1460).

**Qué no hace.** Ventana escalada, SACK, reinicio de la ventana de
congestión tras inactividad, datos urgentes, keepalive, opciones de
timestamps, `shutdown` a medias, `SO_REUSEADDR`. Un solo vecino (la puerta)
e IP fija, como en UDP. Sin espera infinita (plazo máximo 6000 ticks). (RD-02
tampoco tenía congestión, RTT, retransmisión rápida ni cola fuera de orden:
RD-03 los agregó.)

Syscalls. Los fd de TCP son una tabla aparte de la de UDP (4 por proceso en
cada una). `dst` es `(ip << 16) | puerto`, como en UDP. Todas pasan por
`zone_gate`: una zona sin red recibe `-1` y suma `niega`; `zone net`
agrega 12..22. Los punteros se validan antes de tocar nada con el mismo
rango que UDP (`uptr_range_ok`, ahora compartido), pero hasta 4096 bytes.

| Nº | Llamada | Resultado |
|---|---|---|
| 17 | `listen(puerto)` | el fd; `-22` puerto fuera de 1..65535; `-98` en uso; `-24` sin fd o TCB; `-100` red apagada |
| 18 | `accept(fd, plazo)` | fd nuevo; `-9`; `-22` no es escuchador; `-11` nada y plazo 0; `-110`; `-24`; `-99` (RED-05) el escuchador no es de la IP de la zona del proceso |
| 19 | `connect(dst, plazo)` | el fd; plazo 1..6000 (`-22` si no); `-113` sin ARP de la puerta; `-111` rechazada; `-104`; `-110` venció (el intento se aborta); `-24` |
| 20 | `send(fd, buf, largo, plazo)` | bytes copiados al buffer de envío (>= 1; puede ser menos que `largo`); 0 si `largo` es 0; `-14` puntero; `-22` largo; `-99` la IP del socket no es la de la zona del proceso (ZONA-NET-01); `-32` el socket ya no envía; `-104`/`-111` error del socket; `-11` buffer lleno y plazo 0; `-110` |
| 21 | `recv(fd, buf, max, plazo)` | bytes (1..max); **0 = el par cerró y no queda nada**; `-14`; `-22`; error del socket; `-11`; `-110`; `-99` (RED-05) la IP del TCB no es la de la zona del proceso |
| 22 | `close(fd)` | 0; `-9`. RED-05: quita la referencia de ese fd; FIN, RST o la liberación del escuchador solo con la última |

`send` y `recv` duermen igual que el `recv` de UDP (estado 4, plazo en
`udp_wdl`, marco reescrito para repetir la `syscall` al despertar). Cualquier
evento del TCB (segmento aceptado, cambio de estado) pasa a listo a su
dueño (a la del escuchador, si es un hijo sin `accept`); un despertar de más
es inofensivo porque la llamada mira de nuevo. `connect` además guarda su
TCB pendiente por proceso, para que la repetición no abra otra conexión. Al
morir el proceso (`release_proc`) se cierran sus fd como un `close`.

Comandos: `tcp test`, `tcp plant` (escribe `tcpeco`, `tcpcli`, `tcpmulti`,
`tcphog` y `tcpsnd`), `tcp fault` (RD-03), `tcp stat`:
`rx bad tx retx rstout rstin rstdrop est closed dup blk tmo giveup used lst tw
iss ooo oodrop fast rtos full bklog recyc rtts rtt rto cwmax fdrop peak fswap`.
`used` es el número de TCB ocupados (la prueba de fugas exige 0 al
final), `tw` los que están en TIME_WAIT e `iss` el último ISN. Los
contadores de RD-03 (todos al final de la línea) se explican en «TCP
endurecido».

Programas de anillo 3 (`src/user/`):

- `tcpeco`: escucha en 7001. Prueba 9 punteros malos contra 20 y 21 (`tcp ptr
  denied`), `tcp listen`. Conexión 1: devuelve todo en trozos de 1024 hasta
  el EOF del par y cuenta bytes y suma (`tcp eof n=… sum=…`, `tcp echo1 ok`).
  Conexión 2: un mensaje de vuelta y cierra primero (`tcp echo2 ok`). Sale
  con `tcp srv done`.
- `tcpcli`: conecta a 10.0.2.100:7100 (guestfwd). `tcp conn ok`, `tcp
  pause` (duerme 150 ticks en recv, `-110`), envía 3000 bytes (`tcp sent
  n=3000 sum=…`), lee «respuesta» y el EOF (`tcp got ok`), `tcp cli ok`. Luego
  `connect` a 10.0.2.2:1, donde nadie escucha: `-111` (`tcp refused ok`).

Los programas no pueden tener globales: la página de código es de solo
lectura y un `let` global cae ahí (el primer intento de `tcpeco` murió con
`#PF` en 0x400af8). Los totales van a la página de la pila.

**Tamaño.** `scripts/mkaxe.sh` generaba una asignación por byte
(`p[i] = n;`) y el compilador emite unas 7 líneas de ensamblador (≈ 20 bytes de kernel) por
cada byte de la imagen. Con las dos imágenes nuevas el kernel pasaba de 495 KB y
`stage2_big_test` (que exige `kernel.bin + 64 KiB < 0x80000`) fallaba. Ahora
las imágenes se escriben de a 4 bytes (`q[i] = n` con `q: *u32`): el
contenido de los AXE no cambia y el kernel mide menos que antes de TCP
(278 189 bytes, 544 sectores, contra 351 250 y 687). La `.bss` sube de 83 764 a 134 580
bytes (fin de imagen en `0x464C61`, tope `0x600000`).

## TCP endurecido (RD-03)

**Bloques y conexiones simultáneas.** Ocho TCB. Los fd siguen siendo 4 por
proceso y hay dos ranuras de proceso (`exec2`). Cuatro conexiones a la vez
más dos escuchadores caben (6 de 8). El tamaño es un literal repetido en
`tcp.lap` (ver `PEDIDOS_COPIHUE.md`); subirlo cuesta 8 KiB de `.bss` por bloque, y la
`.bss` tiene que terminar bajo `0x480000` (`stage2_big_test`): hoy termina en
`0x47726C`, o sea unos 36 KiB de margen.

**Agotar los bloques.** `tcp_free_tcb` busca uno libre; si no hay, recicla el
TIME_WAIT huérfano más viejo (`recyc`); si tampoco, falla. Entonces:

- un SYN a un escuchador con cola libre recibe RST|ACK (`seq 0`,
  `ack = seq + 1`) y no se reserva nada (`full`);
- un SYN a un escuchador con la cola de 3 hijos llena se descarta sin RST y
  el cliente reintenta (`bklog`);
- `listen` y `connect` devuelven `-24` sin dejar fd ni TCB a medias.

Cerrar un escuchador manda RST a sus hijos SYN_RCVD y los libera; los fd de un
proceso muerto se cierran en `release_proc`. `peak` es el máximo de bloques
ocupados a la vez.

**Cola fuera de orden.** Un segmento adelantado (dentro de la ventana) se copia
al anillo de recepción en su posición final, `rxh + rxn + (seq - rnxt)`, y se
anota en una tabla de 4 bloques por conexión (inicio de secuencia y largo). Los
bloques que se tocan o son contiguos se funden. Cuando llega el hueco, los
bloques que quedan en el punto de lectura pasan a datos en orden sin volver a
copiarse (`tcp_oo_absorb`). Cada segmento adelantado provoca un ACK repetido
(el que cuenta el emisor para la retransmisión rápida). Fuera de la ventana, o
con la tabla llena, el segmento se descarta (`oodrop`). Un FIN adelantado se
ignora: el par lo reenvía cuando se llene el hueco. `ooo` cuenta los
segmentos encolados.

**RTT y RTO (RFC 6298).** Un segmento de datos nuevo por vez lleva
cronómetro (`rseq`, `rts`); el ACK que lo cubre da la muestra R (en ticks de
10 ms). Karn: un segmento retransmitido no se mide. También se mide el
SYN o SYN|ACK si no se retransmitió. Con `srtt` guardado por 8 y `4 * rttvar`:
la primera muestra da `SRTT = R`, `RTTVAR = R / 2`; después
`RTTVAR = 3/4 RTTVAR + 1/4 |SRTT - R|` y `SRTT = 7/8 SRTT + 1/8 R`;
`RTO = SRTT + max(G, 4 * RTTVAR)` con `G = 1` tick. Tres desviaciones de la
RFC, elegidas por el tamaño de los tiempos de esta red de prueba: RTO inicial
50 ticks (la RFC pide 1 s), mínimo 20 (pide 1 s) y máximo 400 (pide al menos
60 s). El timer se duplica en cada vencimiento (se conserva el comportamiento
de RD-02) y un ACK nuevo recalcula el RTO desde `SRTT`/`RTTVAR` (sin muestra
todavía, vuelve a 50). Si el SYN o SYN|ACK se retransmitió, el RTO es de 3 s
al empezar los datos (RFC 6298, 5.7). `rtts` cuenta las muestras, `rtt` y
`rto` son la última muestra y el último RTO calculado.

**Congestión (RFC 5681 y 6582).** Por conexión: `cwnd`, `ssthresh`. Se
envía lo que quepa en `min(ventana del par, cwnd)`.

- Ventana inicial: 2 segmentos (SMSS = MSS del par, tope 1460); `ssthresh`
  muy grande.
- Arranque lento (`cwnd < ssthresh`): cada ACK nuevo suma `min(bytes
  confirmados, SMSS)`.
- Evitación de congestión: cada ACK nuevo suma `SMSS * SMSS / cwnd`.
- Timeout: `ssthresh = max(en vuelo / 2, 2 * SMSS)`, `cwnd = 1 SMSS`, se
  vuelve a mandar desde lo no confirmado (go-back-N). `tc_nxt` retrocede pero
  `tc_max` guarda lo más alto enviado, y un ACK que lo pasa se acepta (el
  código de RD-02 habría tratado ese ACK como «de datos no enviados»; es
  lectura del código, no se reprodujo).
- Retransmisión rápida: al tercer ACK repetido (mismo ack, sin datos, SYN ni
  FIN, misma ventana, hay datos en vuelo) se reenvía el primer segmento sin
  confirmar, `ssthresh = max(en vuelo / 2, 2 * SMSS)` y `cwnd = ssthresh + 3 *
  SMSS`; cada ACK repetido más suma 1 SMSS. Un ACK parcial (RFC 6582) reenvía
  el siguiente hueco y desinfla la ventana; el ACK completo la deja en
  `ssthresh`. `fast` cuenta las entradas a la recuperación.
- Un sondeo de ventana cero no cuenta como congestión. `cwnd` se acota en
  1 MiB. Sin reinicio tras inactividad (RFC 5681, 4.1): no se hizo.

`rtos` cuenta los vencimientos del timer y `cwmax` la `cwnd` más alta vista.
`retx` cuenta todas las retransmisiones (timer, rápida y ACK parcial).

**Fallas inyectadas: `tcp fault`.** Para ejercitar lo anterior con tráfico
real de QEMU sin tocar la red, el propio TCP del invitado puede perder o
reordenar segmentos *con datos*, contados desde el momento del comando:

| Comando | Efecto |
|---|---|
| `tcp fault rxdrop K C` | pierde `C` segmentos seguidos al entrar, desde el K-ésimo |
| `tcp fault txdrop K C` | idem, antes de entregarlos al chip |
| `tcp fault swap K` | retiene el K-ésimo que llega y lo procesa después del siguiente (o a los 20 ticks si no llega otro) |
| `tcp fault off` | desarma todo y entrega lo retenido |

`fdrop` cuenta los perdidos y `fswap` los retenidos. **No es pérdida en la
red:** el segmento ya pasó por el chip, el checksum y el IP; se pierde dentro
del TCP. No usé un filtro de QEMU ni un socat para descartar: socat trabaja
sobre el flujo, no sobre segmentos, y los filtros de QEMU que conozco
(`filter-buffer`, `-dump`, `-mirror`, `-redirector`, `-rewriter`) no descartan
paquetes sueltos; un `filter-redirector` con un relevo en shell sí podría, y no
se intentó. El único corte «de red» de las pruebas sigue siendo `set_link`.

**Programas nuevos** (`src/user/`, `tcp plant` los escribe):

- `tcpmulti`: eco de varias conexiones a la vez con un solo hilo (recv sin
  plazo sobre cada fd, y un recv de 1 tick si la vuelta no hizo nada). Escucha
  en el 7001, o en el 7002 si ya está ocupado: `exec2 tcpmulti tcpmulti`
  levanta dos. Atiende 2 conexiones y termina; imprime `tcp multi listen
  <p>`, `tcp multi <p> n=<bytes> sum=<suma>` por conexión y `tcp multi done <p>`
  (3717 bytes de 4080).
- `tcphog`: abre escuchadores en el 7003, 7004 y 7006, no acepta nunca, y
  espera 400 ticks en el 7006. Sirve para llenar los 8 bloques con hijos
  pendientes. `tcp hog listen`, `tcp hog done -110`.

**Qué se probó y con qué, y qué no.**

- `tcp test` (sin dispositivo, con las interrupciones apagadas para que los
  ticks no se muevan solos): cola fuera de orden con bloques que se funden,
  solapados, duplicados, fuera de ventana, FIN adelantado, tabla llena y
  contenido leído byte a byte (`tcp test ooo ok`); RTT con valores exactos
  calculados a mano (R = 8, 8, 16: `SRTT` 64, 64, 72, `4 RTTVAR` 16, 12, 17,
  `RTO` 24, 20, 26), Karn y RTO de 3 s tras retransmitir el SYN|ACK (`rtt`);
  arranque lento, evitación (+486 con SMSS 1460 y `cwnd` 4380), timeout,
  ACK que pasa `tc_nxt` retrocedido, 3 ACK repetidos, inflado, ACK parcial y
  completo (`cc`); 8 bloques llenos, RST|ACK, `-24` en `listen` y `connect`,
  cola de 3 llena sin RST, liberación al cerrar, reciclaje de TIME_WAIT
  (`full`); `swap`, `rxdrop`, `txdrop` y la entrega retenida por tiempo
  (`fault`). Se verificó con una mutación (se quitó `tcp_oo_absorb`): la prueba
  falló en el chequeo 106.
- En QEMU con tráfico real: ver «RD-03» en «Prueba».
- La retransmisión rápida está probada sin dispositivo (`tcp test cc`) y, desde
  EX-04, en QEMU con pérdida real: ver «EX-04: retransmisión rápida» más abajo.
  En las pruebas de eco de RD-03 sigue sin pasar (`fast 0`, recuperación por
  timer); no se investigó por qué en esas corridas. Lo que sí se sabe: el
  búfer de envío es de 4096 bytes, así que con segmentos de 1460 caben 3 en
  vuelo y uno perdido deja a lo más 2 ACK repetidos, uno menos que los 3 de
  RFC 5681. Por eso la prueba de EX-04 manda en trozos de 256.
- Ningún corte de red de un solo segmento: la pérdida real es la del
  `tcp fault`. El reordenamiento también es inyectado.
- No se probó `exec2` dentro de una zona, ni más de dos procesos.

## Servidor HTTP (WEB)

`src/user/httpd.lap` es un servidor HTTP/1.0 mínimo de anillo 3, sobre las
syscalls TCP 17, 18, 20, 21 y 22 (HTTP-02 suma la 33 y la 34, abajo). Es un
AXE2 del compilador (`--flat 0x400000 --axe2 --checked`): las cadenas van en
la página de datos y los búferes (petición de 2048, cabecera de 512, cuerpo
de 2048 y trozo de archivo de 4096) en la bss. Con `--checked`, un índice fuera de un arreglo global es un `ud2` y
muere solo httpd. `tcp plant` lo escribe en la raíz como `httpd`.

```
fs format
tcp plant
net up
exec httpd            # o: zone create w 16 / zone net w / zone exec w httpd
```

Escucha en el 80. HTTP-03: en la zona global (y en una zona con la 29 y la 31)
cada conexión la atiende un hijo de `fork` y el padre vuelve a `accept` en
seguida (abajo, «HTTP-03»); en una zona sin la 31 atiende una conexión a la
vez, como antes (las que llegan mientras tanto esperan en la cola del
escuchador). Lee hasta la línea en blanco
(`\r\n\r\n` o `\n\n`), con 5 s de plazo por `recv`; contesta con `HTTP/1.0`,
`Server`, `Content-Type`, `Content-Length` y `Connection: close`, y cierra él
(el FIN sale del invitado; los TCB quedan en TIME_WAIT del lado del invitado).

| Petición | Respuesta |
|---|---|
| `GET` o `HEAD` `/` | 200, `text/html; charset=utf-8`: `/www/index.html` si existe (HTTP-02); si no, una página con el lema `LapageriaOS: Seguro por diseño. Observable. Escrito por un copihue.` y enlaces a `/estado`, `/zonas` y `/fs` |
| `GET` o `HEAD` `/estado` | 200, `text/plain` (abajo); 503 si la syscall 7 no da los datos (en una zona) |
| `/zonas`, `/fs`, otra ruta | HTTP-02, abajo: el resumen en vivo o un archivo de `/www`; 400, 403, 404 o 500 |
| método que no es `GET` ni `HEAD` | 501, con `Allow: GET, HEAD` |
| sin dos espacios, ruta sin `/` inicial, versión que no es `HTTP/1.0` ni `HTTP/1.1`, o más de 2048 bytes sin línea en blanco | 400 |
| el par cierra o pasan 5 s antes de la línea en blanco | nada: cierra |

`HEAD` lleva la misma cabecera que `GET` (con el `Content-Length` del cuerpo)
y no manda el cuerpo. La consulta (`?...`) no cuenta para `/` ni para los endpoints (en un archivo de `/www` es 400). No hay
HTTP/0.9 (una línea sin versión es 400), ni keep-alive, ni cuerpo de petición
(se ignora). Por cada respuesta httpd imprime `httpd <código> <método>
<ruta>` (`httpd 400 -` si la línea no se entendió; la ruta, hasta 48
caracteres, con `?` en lo que no es imprimible).

**El shell mientras corre.** `exec` llama a `sched_go`, que no vuelve hasta
que salen todos los procesos: el shell no responde mientras httpd corre (en
segundo plano hay que usar una zona: `zone boot <z> bg`). Por eso httpd sale
solo: si pasan 60 s sin conexiones (6000 ticks) cierra el escuchador, espera a
sus hijos, imprime `httpd fin peticiones=N` y hace `exit`; `exec` imprime
`exec ok` y vuelve el shell. Cada conexión reinicia esos 60 s.

### `/estado`

```
ticks 12345
hz 100
segundos 123
mem_libre_paginas 30290
mem_libre_kib 121160
zona_ticks_cobrados 456
peticiones 7
```

- `ticks`: la variable `ticks` del kernel (`idt.lap`), que sube 1 en cada IRQ
  del PIT a 100 Hz desde `pit_init` en el arranque. Leída **en el momento de
  la petición**, no es una foto.
- `segundos`: `ticks / 100`, truncado. Es tiempo desde el arranque del kernel
  medido por el PIT, no la hora.
- `mem_libre_paginas`: `pmm_free` (`pmm.lap`), marcos de 4 KiB libres en el
  pool del PMM (los primeros 128 MiB que cubre el bitmap, sin lo que está
  bajo 1 MiB ni la imagen del kernel). Leído en el mismo instante que
  `ticks`. Ya descuenta las páginas del propio httpd. `mem_libre_kib` es ese
  número por 4.
- `zona_ticks_cobrados`: la syscall 28 (`zcpu_sys_ticks`), `zcpu_tot` de la
  zona de httpd: cuántos ticks del PIT encontraron como proceso actual, en
  estado 2, a uno de esa zona (`zcpu_tick`, `sched.lap`). **No es CPU usada.**
  Un proceso solo que espera en `accept` o `recv` (`tcp_sleep`) hace `sti;
  hlt` dentro de la syscall sin dejar el estado 2 (solo pasa a 4 si hay otro
  proceso al que cambiar), así que esos ticks también se cobran: con httpd
  solo, el número sube casi lo mismo que `ticks` (la prueba vio 202 en 2 s,
  todo ese tiempo esperando conexiones). Con `exec` la zona es la global (0),
  que nunca se reinicia: suma lo cobrado a todos los procesos de la zona
  global desde el arranque, no solo a httpd. En una zona se reinicia al
  crearla y al hacer `zone cpu`, y la 28 solo está si la zona tiene `zone
  sched`; si la 28 da error la línea no sale.
- `peticiones`: respuestas que mandó este httpd desde que arrancó, contando
  esta.

**De dónde salen `ticks` y `pmm_free`: el nombre `@estado` de la syscall 7.**
No había syscall para leerlos desde anillo 3, y no se agregan (la etapa 4 usa
los números desde el 29). Las opciones eran:

1. Una página de datos al final de la imagen, escrita al grabar el programa.
   El formato lo permite (AXE2 trae datos; `exec_fill` / `httpd_fill` podrían
   parcharlos antes de `fs_write`), pero es una foto del momento de `tcp
   plant`: los ticks no avanzarían entre peticiones y la memoria libre no
   sería la de ahora. Para un `/estado` eso es un valor inventado.
2. Un servicio del kernel sin número nuevo: la syscall 7 (leer un archivo)
   con un nombre reservado. Es lo que se hizo.

`zone_sys_read` (`zone.lap`) mira el nombre antes de resolver la ruta: si es
`@estado`, no toca el disco; copia en los datos de E/S (`uio_base() + 0xC00`,
`0x410C00` en un AXE2) dos u64, `ticks` y `pmm_free`, y devuelve 16. La
syscall entra con IF en 0 (`FMASK` = `0x200`), así que los dos valores son del
mismo instante. Reglas:

- Solo la zona global. En una zona devuelve -1 por la negación de ruta (cuenta
  en `niega`, sonda 19 con b = 3), como un nombre fuera de su raíz: la memoria
  libre de todo el sistema y el reloj global no son de la zona. httpd en una
  zona contesta `/estado` con 503 y `estado no disponible: syscall 7 = -13` (negación de ruta, ZONAS-01; antes -1).
- `max` menor que 16: -9.
- La syscall 6 con `@estado`: -12 en la global, -1 en una zona (no se puede
  crear un archivo que la 7 no dejaría leer). Un archivo `@estado` creado
  desde el shell (`fs`) sigue existiendo, pero la 7 no lo lee.

ZONAS-IP: si la raíz de httpd tiene el archivo `sitio` (hasta 32 bytes), la
página de `/` agrega `<p>sitio: ...</p>` con su texto (letras, cifras,
espacio, `.`, `-` y `_`; lo demás se salta). Con una zona por IP se ve cuál
contestó. Sin el archivo no cambia nada (la prueba WEB no lo crea).

## HTTP-02: archivos de `/www`, `/zonas` y `/fs`

httpd sirve archivos del FS v2 bajo `/www` y dos páginas de observabilidad
en vivo. Dos syscalls nuevas (`zone.lap`, despacho en `usermode.lap`); ningún
`import` ni `*_img.lap` nuevo.

| Petición | Respuesta |
|---|---|
| `GET`/`HEAD` `/` | `/www/index.html` si existe (200, `text/html`); si no existe o no hay FS v2, la página de siempre |
| `/estado`, `/zonas`, `/fs` | los endpoints; se enrutan **antes** que `/www`, así que `/www/estado`, `/www/zonas` o `/www/fs` no los tapan. La consulta no cuenta |
| `/<ruta>` | el archivo `/www/<ruta>`: `.html`/`.htm` `text/html`, `.css` `text/css`, el resto `text/plain` (todos `charset=utf-8`) |

Códigos, uno por hecho (regla `sshhole`):

| Código | Cuándo |
|---|---|
| 400 | ruta mala, rechazada **antes** de tocar el FS: algo que no sea letra ASCII, cifra, `-`, `_`, `.` o `/` (control, NUL, `>= 0x7f`, `\`, `%`, `#`, `:`, `~`...); un nombre vacío (`//`, `/` al final); un nombre que empieza con `.` (`.`, `..`, ocultos); un nombre de más de 15 bytes; más de 63 bytes; una consulta en un archivo |
| 403 | directorio (no hay listado); zona sin la syscall 33 en su máscara; `/zonas` o `/fs` fuera de la zona global |
| 404 | no existe (también si un nombre del medio es un archivo, o si no hay FS v2) |
| 500 | error de disco o FS roto (p. ej. CRC malo), o un código inesperado de la syscall (el cuerpo trae el número) |
| 503 | `/fs` sin FS v2; `/estado` en una zona (como antes) |

**Syscall 33 `www_read(buf, max, off)` → `(bytes, tamaño)`.** La ruta
relativa a `/www` va en la página de E/S + `0x800` (hasta 63 bytes y un 0).
El kernel la vuelve a validar (`www_rel_ok`) y arma `/www/<ruta>` en la zona
global o `/zonas/<nombre>/www/<ruta>` en una zona: no hay forma de salir de
`/www` de la raíz de la zona. Copia hasta `max` (1..4096) bytes desde `off`
al búfer del usuario (`uptr_range_ok`, escribible) y da en `rdx` el tamaño
del archivo; httpd manda el archivo de a 4096 bytes. En una zona es un bit
más de la máscara: `zone create` no lo da y un manifiesto lo pide con
`syscalls=...,33` (`zm_sys_allowed`). Sin él, -1 como cualquier syscall
fuera de la máscara (la prueba de ataques de zona sigue viendo -1 en todo
número que no tiene); en `/` httpd sirve entonces la página de siempre.
Códigos: -5 E/S o
FS roto, -7 no existe, -13 ruta inválida (cuenta en `niega`), -14 búfer malo,
-19 sin FS v2, -20 un nombre del medio no es directorio, -21 es un
directorio, -22 argumentos.

**Syscall 34 `obs(tipo, buf, max)`.** Solo la zona global: ningún manifiesto
la puede pedir, así que fuera de la global es -1 (máscara, suma `niega`), y
`obs_sys` lo vuelve a mirar. Tipo 1: un registro de 144 bytes por zona viva (ranura, `zone_st`,
tope y páginas, máximo, procesos, `niega`, `fuga`, cuota y ticks de CPU, tope
total, IP, bg y nombre); `rax` = registros escritos, `rdx` = zonas vivas. Tipo
2: 304 bytes del superbloque vivo (bloques totales, usados según el bitmap,
libres, snapshots, generación, raíz y, por snapshot, nombre, generación y
raíz). Errores: -14, -19, -22, -5.

**Candados.** Las dos toman `LK_FS | LK_ZONE` al entrar (`lk_sys_mask`,
como la 6 y la 7), juntos y en el orden de `lock.lap`; no duermen, así que
los sueltan al volver (`lk_drop_owner`). Si el shell tiene uno, la syscall
espera con `lk_park`, como siempre.

Ejemplo (la corrida de la prueba; `generacion` y `raiz` varían):
```
/zonas                                   /fs
zonas_vivas 2                            bloques_total 1024
zona 0 global estado=global pag=0/- ...  bloques_usados 101
zona 1 w estado=sin-manifiesto           bloques_libres 923
  pag=0/16 max=0 proc=0/2 niega=0        snaps 1
  fuga=0 cpu=0/20 ticks=0 tope=- ip=-    generacion 24
  bg=0                                   raiz 70
                                         snap s1 gen=21 raiz=55
```

`bloques_usados` y `bloques_libres` son los de `fs stat` (bitmap); el desglose
vivo / snapshots / huérfanos sigue siendo de `fs stat` en el shell.

## HTTP-03: httpd concurrente con `accept()` + `fork()`

Hasta HTTP-02 httpd atendía una conexión a la vez: un cliente que abría la
conexión y no terminaba la petición dejaba a todos los demás en la cola del
escuchador hasta 5 s por cada `recv`. HTTP-03 usa el patrón clásico de UNIX
sobre los sockets heredados de RED-05. Solo cambia `src/user/httpd.lap` (y
`tcp_reset` en el arranque, abajo); ninguna syscall nueva.

```
c = accept(lfd, plazo)            padre
pid = fork()
  hijo:  close(lfd); serve(c); close(c); exit(0 contestó | 1 sin petición)
  padre: close(c); vuelve a accept
```

- **Hijo.** Cierra en seguida el escuchador heredado (el padre sigue
  escuchando: solo el último `close` lo cierra de verdad), atiende la petición
  entera con el mismo código de siempre (`/`, `/estado`, `/zonas`, `/fs`,
  `/www`, 400/403/404/500/501/503, `GET` y `HEAD`), cierra la conexión (es la
  última referencia: sale el FIN) y sale con 0 si contestó o con 1 si el par
  cerró o venció el plazo antes de la línea en blanco. Un código por hecho: 0
  y 1 son de httpd, 256 + vector es un hijo muerto por una excepción (fork.lap).
- **Padre.** Suelta su referencia a la conexión y vuelve a `accept`. Cuenta las
  respuestas por el código de salida de cada hijo que recoge: `peticiones` de
  `/estado` (en el hijo, la cuenta del padre al hacer fork, más esa) y `httpd
  fin peticiones=N` siguen siendo las respuestas que vio el cliente.
- **Cosecha sin bloquear.** Antes de cada fork, con hijos vivos, el padre cede
  la CPU una vez (syscall 4: el hijo que ya cerró su conexión termina de
  salir) y recoge con `wait(-1, 1)` a todos los que salieron (`WAIT_E_ALIVE`
  corta). Con hijos vivos, `accept` usa plazos de 100 ticks y recoge en cada
  vencimiento aunque no lleguen conexiones; sin hijos, un solo `accept` con lo
  que queda de los 60 s. Los 60 s de inactividad se cuentan igual que antes.
  Al terminar espera (`wait(-1, 0)`) a todos los hijos vivos y recién entonces
  imprime `httpd hijos ...` y `httpd fin peticiones=N`.
- **Tope: 4 hijos vivos** (`HKIDS`), por debajo de los límites del kernel: el
  escuchador llega a 1 + 4 = 5 referencias (los hijos que todavía no lo
  cerraron) de las 6 de `SOCK_REFMAX`; 1 + 4 ranuras de las 8 de `NPROC`; el
  escuchador, 4 conexiones y la que entra son 6 de los 8 TCB. Con 4 vivos el
  padre espera a que salga uno (`wait` bloqueante) antes de aceptar otra: las
  conexiones nuevas esperan en la cola del escuchador. Un cliente lento ocupa
  un hijo, no el servidor.
- **Degradación.** Si `fork` falla (-1 la zona no tiene la 29, -41 tabla
  llena, -43 tope de procesos de la zona, -42 cuota de páginas, -40 sin
  memoria, -45 tope de referencias), httpd imprime `httpd fork <código> en
  linea` y atiende esa conexión él mismo, como antes; fork no dejó nada (deshace
  lo sumado). Con -1 deja de intentarlo.
- **Modo.** Al arrancar, `wait(-1, 1)` sin hijos da `WAIT_E_NOCHILD` (-60) si
  la zona tiene la 31: `httpd modo fork tope=4`. Si la niega (-1, suma una a
  `niega`): `httpd modo en-linea wait=-1` y nunca hace fork (no podría recoger
  a sus hijos). Las zonas de `zone create` y los manifiestos sin `29,31` (todas
  las pruebas viejas con httpd en una zona) siguen en línea, con el mismo
  `accept(lfd, 6000)` de siempre.
- **Al salir**, en modo fork: `httpd hijos fork=F recogidos=R vivos=0 max=M
  mudos=U muertos=K en-linea=L forkfail=E` (F = R: ningún zombi; M el máximo de
  hijos a la vez; U los que salieron sin petición; K los muertos por una
  excepción, con su línea `httpd hijo pid=P muerto code=C`).

Un hijo nuevo cuesta sus tablas y las páginas que escribe (COW): 8 marcos
mientras contesta `/estado`, que vuelven todos al salir (`exit pid=N
freed=14`: las 14 páginas del mapa, compartidas o propias). Un hijo en una zona
con cuota cuenta en el cupo de páginas y de procesos de la zona.

**Arranque: `tcp_reset`.** `kmain` llama a `tcp_reset()` después de
`zone_init`. La `.bss` dejaba `tc_own` en 0 («el fd de la ranura 0») en los 8
TCB, y `net socks` contaba `bad=8` en un arranque limpio hasta que `tcp test` o
un cierre los reiniciaba; ahora un TCB libre tiene `tc_own = -1` desde el
arranque y `net socks` da `bad=0` antes y después de usar TCP.

## IP locales (ZONAS-IP)

Modelo shared-IP de Solaris: una sola e1000, una MAC y varias IP locales,
una por zona. Código: `net_ip_live`, `net_sock_lip` (`net.lap`),
`zone_local_ip` (`zone.lap`), `udp_lip` (`udp.lap`) y `tc_lip` (`tcp.lap`).

| Zona | IP local |
|---|---|
| global (0) | `10.0.2.15` (`NET_IP_GLOBAL`), siempre |
| con manifiesto e `ip=A.B.C.D` | esa IP, viva mientras la zona está `running` |
| con manifiesto sin `ip=` | ninguna: sin red (`-101` al abrir un socket) |
| sin manifiesto (`zone create <nombre> <páginas>` + `zone net`) | la de la global, como antes de ZONAS-IP |

La IP de una zona se valida en `zone create` (`docs/zonas.md`, «IP por
zona»): bien escrita, no reservada (0/8, 127/8, 224/4, 240/4, la puerta
`10.0.2.2`) y no repetida (ni la de la global ni la de otra zona). El
kernel no conoce la máscara de la red: `10.0.2.0` o `10.0.2.255` pasan, y
una IP fuera de `10.0.2.0/24` también, aunque slirp no la va a alcanzar.

**ARP.** `net_arp` contesta un who-has si la IP preguntada es local y viva
(`net_ip_live`): la global, o la de una zona `running`. La respuesta lleva
esa IP de origen (`spa`). Una zona `defined`, `exited`, `halted` o
`cpu-stopped` no contesta: no tiene procesos que atiendan. Lo que slirp ya
tenía en su caché ARP para esa IP sigue llegando, y `net_ip` lo descarta.

**Entrada.** `net_ip` descarta todo destino que no sea una IP local viva.
UDP entrega a un socket por (IP destino, puerto) (`udp_sock_at`); TCP busca
la conexión por (IP destino, puerto destino, IP y puerto del par)
(`tcp_find`) y el escuchador de un SYN por (IP destino, puerto)
(`tcp_find_listen`). Una zona no ve ni roba lo que va a otra IP: un
datagrama a `10.0.2.17:9000` no llega a un socket de `10.0.2.16:9000`. Sin
socket en esa (IP, puerto): ICMP port-unreachable o RST, desde esa IP.

**Salida.** Todo lo que arma un socket (UDP, segmentos TCP, RST de una
conexión) lleva de origen la IP local del socket, también en la
pseudo-cabecera del checksum. El hijo de un escuchador hereda su IP; un
`connect` sale de la IP de la zona del proceso. El destino Ethernet sigue
siendo la MAC de la puerta.

**Sockets.** `bind` (12) y `listen` (17) llevan la IP pedida en los bits
16..47 del argumento, como el `dst` de `send`: `puerto | ip << 16`. 0 es
«la IP de mi zona» (un programa de antes pasa solo el puerto). Hasta
ZONAS-IP un argumento con bits sobre el 15 daba -22; no se usó un argumento
nuevo porque un programa viejo no deja `rsi` en 0 (el compilador solo carga
los argumentos que se nombran). Resultados, en este orden:

| Código | Cuándo |
|---|---|
| -1 | la syscall no está en la máscara de la zona (negación, `zone_gate`) |
| -101 | la zona no tiene IP (`NET_E_NOIP`); también `connect` (19), antes de mirar los argumentos |
| -100 | la red está apagada |
| -22 | argumento negativo, de más de 48 bits, o puerto fuera de 1..65535 |
| -99 | la IP pedida no es la de la zona (`NET_E_ADDR`): la de la global, la de otra zona o cualquier otra |
| -98 | ese puerto ya está abierto en esa IP; en otra IP, sí se puede |
| -24 | sin fd o sin bloque libre |

Cada uno es un hecho distinto: -1 «no te dejo», -101 «tu zona no tiene
red», -100 «la red está apagada», -99 «esa IP no es tuya».

Dos zonas pueden escuchar el 80 a la vez si tienen IP distinta. La prueba
es `tests/qemu_zoneip_test.sh` (ver `docs/zonas.md`, «Prueba de ZONAS-IP»).

## IP exclusiva por zona (ZONA-NET-01)

`zone ip <nombre> [a.b.c.d|off]` (desde el shell, solo la zona global) le pone
o le quita a una zona que ya existe su IP exclusiva: el mismo `zone_ip[z]` que
la clave `ip=` de un manifiesto, con las mismas pruebas (`zm_ip`), en una zona
con manifiesto o sin él. El comando, los códigos y la persistencia están en
`docs/zonas.md`, «IP exclusiva con zone ip». Lo que cambia en la red:

| Zona | IP local (`zone_local_ip`) | viva (`net_ip_live`: contesta ARP y recibe) |
|---|---|---|
| global (0) | `10.0.2.15`, fija (`zone ip global` da 85) | siempre |
| con manifiesto e IP (`ip=` o `zone ip`) | esa IP | solo `running` (`defined`, `exited`, `halted` y `cpu-stopped` no) |
| con manifiesto sin IP | ninguna: sin red (`-101`) | — |
| sin manifiesto con IP (`zone ip`) | esa IP (antes de ZONA-NET-01 era siempre la de la global) | mientras la zona exista y tenga las syscalls de red (`zone net`) |
| sin manifiesto sin IP | la de la global, como antes | (la de la global) |

**ARP e ICMP.** `net_arp` contesta un who-has por una IP de zona solo si está
viva, con esa IP de origen. El eco ICMP (`net_send_echo_reply`) y el
port-unreachable de UDP (`udp_icmp_build`) salen de la IP a la que iba el
paquete, que `net_ip` ya vio viva: un ping a `10.0.2.21` lo contesta
`10.0.2.21`, y a una zona `halted` no lo contesta nadie.

**Entrada.** Nada cambia en la clave: UDP por (IP destino, puerto), TCP por
(IP destino, puerto, par) y el escuchador por (IP destino, puerto). Como
`bind` y `listen` solo aceptan la IP de la zona del proceso (`net_sock_lip`,
-99 para otra) y dos zonas vivas no comparten IP (61), lo que va a la IP de la
zona A solo puede encontrar sockets de procesos de A. Encima de eso,
ZONA-NET-01 agrega un segundo candado (`net_sock_zone_ok`, `net.lap`): al
entregar (`udp_rx`; `tcp_rx_main` para la conexión y para el escuchador de un
SYN) el socket tiene que ser de un proceso cuya zona tiene esa IP local. Si no
(un proceso de la global que abrió un socket en `10.0.2.15` y después pasó a
una zona con IP propia con la syscall 9), se descarta en silencio y suma
`net ip drop=` en `net stat`. Los sockets del kernel (`udp test`, `tcp test`,
`udp kbind`) y los TCB sin fd no se miran.

**Salida.** `send` de UDP (13) y de TCP (20) mira lo mismo antes de mandar: si
la IP del socket no es la de la zona del proceso, -99 (`NET_E_ADDR`) y no sale
nada. Así un socket de una zona con IP exclusiva siempre sale con esa IP, en la
cabecera IPv4 y en la pseudo-cabecera, nunca con `10.0.2.15` ni con la de otra
zona.

**Cambiar la IP.** Con la zona en marcha (`running`, o con procesos vivos o
zombis: `zone_busy`) `zone ip` da 84 y no toca nada: sus sockets siguen atados
a la IP de antes. Sin procesos no hay sockets de UDP ni TCP con fd; los TCB
huérfanos (TIME_WAIT, cierres en curso) que quedaron en la IP vieja se sueltan
(`tcp_drop_lip`), para que otra zona que la tome no herede esas conexiones. El
cambio se hace con IF en 0 (la IRQ de red lee `zone_ip`) y bajo `LK_ZONE` y
`LK_NET` (`cmd_locks`).

**`net stat`.** Después de `net live`, una línea por IP local:

    net ip 0 global 10.0.2.15 viva=1
    net ip <id> <nombre> <a.b.c.d> viva=<0|1>    (zonas con IP exclusiva)
    net ip drop=<entregas o envíos negados por net_sock_zone_ok>

**Socket del kernel en la global.** Con zonas en segundo plano el shell no arma
procesos, así que para que la global escuche un puerto a la vez que las zonas
hay un socket UDP del kernel (dueño `UDP_K1`) en `10.0.2.15`: `udp kbind
<puerto>` (`udp kbind <puerto> ok`, o `udp kbind fail -22|-98|-24`), `udp kq`
(`udp kq <puerto> n=<datagramas> dato=<el primero o ->`, vacía la cola; `udp kq
fail -9` sin socket) y `udp kclose`. No contesta: solo cuenta lo que le llega.
`udp test` lo cierra (`udp_reset`).

La prueba es `tests/qemu_zonanet01_test.sh` (`docs/zonas.md`, «Prueba de
ZONA-NET-01»).

## Candado LK_NET (RED-04)

Con zonas en segundo plano el shell es apropiable (docs/zonas.md, «Candados y
shell apropiable») y los comandos de red ya no tienen que ser exclusivos.
`LK_NET` es el cuarto candado durmiente de `lock.lap`. Protege el estado de
la red que no es de la IRQ: la tabla de sockets UDP y los TCB de TCP tal como
los ven una syscall o el shell, `net_on`, `net_gw` y los contadores de
`net|udp|tcp stat`.

- **Syscalls.** 12..15 (UDP) y 17..22 (TCP) toman `LK_NET` al entrar
  (`lk_sys_mask`, `lk_sys_enter`). recv de UDP (14) toma además `LK_CON`,
  por el aviso `udp block`. La 16 (`ticks`) no toca la red y no lo toma. Si
  el shell lo tiene, la syscall no gira: `lk_park` deja su marco listo para
  volver a ejecutar el `syscall`, y no se la vuelve a elegir hasta que el
  shell lo suelte.
- **Esperas.** Ninguna espera de red se hace con `LK_NET` tomado. Un recv,
  accept, connect o send con plazo que duerme lo suelta al ceder la CPU
  (`switch_to`, `bg_leave`) o al dormir con `sti; hlt` en primer plano
  (`lk_sleep`/`lk_wake`). Al despertar vuelve a ejecutar el `syscall`, y
  `lk_sys_enter` lo toma de nuevo (o espera con `lk_park`). Un proceso que
  muere o se retira (exit, `zone halt`, el `cputot`, un fallo) lo suelta en
  `release_proc` (`lk_slot_gone`, `lk_drop_owner`). Si estaba esperándolo,
  deja de esperar (`esperas-muertas` en `lock`).
- **IRQ.** `irq_net` nunca lo toma, y tampoco el PIT (`udp_tick`,
  `tcp_tick`) ni el teclado. Los anillos RX/TX y el búfer de envío siguen
  protegidos con secciones cortas `irq_save` (`cli`) sin esperar. La IRQ
  entrega a los sockets con IF = 0, así que nunca ve una syscall a medias. Si
  la IRQ esperara un candado durmiente, se podría trabar contra el dueño
  interrumpido.
- **Shell.** `net ...`, `udp ...` y `tcp ...` toman `LK_NET` (salvo `udp|tcp
  plant`, que toman `LK_FS`: escriben un programa con `exec_buf`). `zone halt`
  y `zone destroy` toman `LK_ZONE` y `LK_NET`, porque `release_proc` cierra
  los sockets de los procesos que retiran. `net ping` y `net arp` sueltan
  `LK_NET` entero mientras esperan la respuesta y lo retoman al despertar
  (`lk_shell_pause`, `lk_shell_unpause`; `pausas` en `lock`). Las zonas
  siguen con su red mientras el shell espera.

**Orden (estricto).** `LK_FS`, `LK_ZONE`, `LK_NET`, `LK_CON`. Un comando que
necesita varios los toma en ese orden (`lk_shell_take` recorre los bits de
menor a mayor). `LK_CON` es siempre el último: `putc` lo toma por línea. Si
el shell toma uno de menor rango que otro que ya tiene, `desorden` lo cuenta
en `lock` (debe quedar en 0). Solo `lock hold|run` anida a propósito y ahí no
se cuenta. `lock hold net <ticks> [comando]` y `lock run net <ticks>
<comando>` sirven para probar las esperas.

**Con zonas en segundo plano**:

| Comando | Con zonas en segundo plano | Por qué |
|---|---|---|
| `net stat`, `udp stat`, `tcp stat` | sí (`LK_NET`) | solo leen |
| `net ping`, `net arp` | sí (`LK_NET`, que sueltan mientras esperan) | un eco ICMP o una pregunta ARP a la puerta con el chip ya prendido; no arman ni apagan nada |
| `udp plant`, `tcp plant` | sí (`LK_FS`) | escriben programas en el fs |
| `net` | no: `shell busy` | arma el chip, prueba y lo apaga |
| `net up`, `net down` | no: `shell busy` | reinician o apagan el e1000; `net down` borra todos los sockets (`udp_reset`, `tcp_reset`) |
| `net hold N` | no: `shell busy` | calla la IRQ del chip para todos |
| `udp test`, `tcp test` | no: `shell busy` | `udp_reset`, `tcp_reset`: borran los sockets de las zonas |
| `tcp fault ...` | no: `shell busy` | pierde o reordena los segmentos de todas las zonas |

No hay comando `http` en el shell: el servidor HTTP es `httpd`, un programa de
anillo 3 (ver «Servidor HTTP»), y sus syscalls son las de TCP de arriba.

`net arp` y `net ping` necesitan el chip prendido (`net up`). Cada resultado
tiene su propia línea:

| Línea | Qué pasó |
|---|---|
| `net arp ok ticks=<n>` / `net ping ok ticks=<n>` | llegó la respuesta de `10.0.2.2`, n ticks después |
| `net arp fail off` / `net ping fail off` | el chip no está prendido |
| `net arp fail tx` / `net ping fail tx` | el chip no tomó la trama (DD) |
| `net ping fail csum` | el eco armado no da su checksum |
| `net arp fail tmo` / `net ping fail tmo` | no hubo respuesta en 100 ticks |

## Sockets heredados en fork (RED-05)

Hasta RED-05 el hijo de un `fork` (syscall 29) nacía sin sockets. Ahora hereda
todos los del padre, UDP y TCP (también un escuchador y una conexión aceptada
o conectada), y el socket de abajo cuenta cuántos fd lo apuntan.

**Modelo.** Las tablas de fd por proceso ya existían: `udp_fdmap` y
`tcp_fdmap`, 4 fd UDP y 4 TCP por dueño (las 8 ranuras de proceso y los dos
dueños del kernel), cada entrada = socket + 1. RED-05 agrega la cuenta de
referencias en el socket: `udp_ref[8]` (`udp.lap`) y `tc_ref[8]` (`tcp.lap`).
Es siempre el número de entradas de fd que apuntan a ese socket. `udp_owner` y
`tc_own` quedan como «un dueño cualquiera» (para el `tc_own < 0` de huérfano,
que sigue valiendo justo cuando `tc_ref` es 0).

- `bind`, `listen`, `accept` y `connect` dejan la primera referencia (1).
- `fork` (`sys_fork`, `fork.lap`) copia cada fd del padre en el hijo con el
  **mismo número** y suma una referencia (`udp_fork_dup`, `tcp_fork_dup`). Lo
  hace después de armar las tablas del hijo y antes de compartir sus páginas.
  Un `connect` a medias (`tcp_cpend`) no se hereda.
- `close` (15, 22) quita solo la referencia de ese fd. Si quedan otras, el
  socket no cambia: UDP no suelta el puerto ni la cola; TCP no manda FIN ni RST,
  y un escuchador conserva su cola de hijos. Con la última, el cierre de
  siempre: el puerto queda libre y la cola vuelve al pool (UDP); FIN después de
  los datos, RST si hay datos sin leer, o el escuchador con RST a sus hijos
  SYN_RCVD (TCP).
- La salida normal, `exit` con código, la muerte por un fallo de anillo 3
  (`user_kill`, `doom_reap`), `proc_kill` (26), `zone halt` y el tope de CPU
  pasan todos por `release_proc`, que cierra cada fd con el `close` de arriba:
  solo se van las referencias de ese proceso.
- `exec` (30) no toca los fd (no hay `close-on-exec`): el socket sigue abierto
  con la imagen nueva hasta que el proceso lo cierra o termina.

**Despertar.** Un datagrama despierta a **todos** los dueños dormidos en recv
de ese socket (`udp_rx`); un evento de un TCB, a todos los dueños dormidos con
un fd a ese TCB, o a los del escuchador si es un hijo sin `accept`
(`tcp_event`). Cada uno vuelve a ejecutar su syscall: el primero se lleva el
dato y los demás vuelven a dormir.

**Tope y errores.** `SOCK_REFMAX` = 6 referencias por socket (`net.lap`). Con
un socket del padre ya en el tope, `fork` da **-45** (`FORK_E_SOCK`, nuevo en
`fork.lap`; -40..-44 siguen siendo NOMEM, NOSLOT, QUOTA, NPROC y MAP). La tabla
de fd del hijo es nueva y del mismo tamaño que la del padre, así que no se
puede llenar; el único límite que se agota es ese tope. Lo que fork alcanzó a
sumar se deshace: `udp_fork_dup` y `tcp_fork_dup` sacan lo suyo, y si falla lo
de después (el TCP tras el UDP, o sin memoria y cuota en `fork_space`),
`release_proc` del hijo cierra sus fd, que solo quita esas referencias. Ningún
socket queda con una de más y el hijo no queda a medias. Los códigos de siempre
no cambian: `close` de un fd que no es del proceso es -9 (también el que ya
cerró su referencia mientras otro sigue usando el socket).

**Zonas.** El hijo de un fork está en la zona del padre (`proc_zone`), así que
los sockets heredados tienen la IP de su zona y las comprobaciones de
ZONA-NET-01 siguen valiendo en los dos. Con varios dueños se miran todos:

- Entrega (`udp_rx`; `tcp_rx_main` para la conexión y para el escuchador de un
  SYN): `udp_zone_ok` / `tcp_zone_ok` exigen que **todos** los procesos con un
  fd a ese socket sean de la zona dueña de su IP. Si uno no lo es (un hijo que
  heredó el socket y pasó a otra zona con la syscall 9), no se entrega nada y
  suma `net ip drop=`: lo que va a la IP de una zona no queda en una cola que se
  lea desde otra.
- `send` (13, 20), y desde RED-05 también `recv` (14, 21) y `accept` (18):
  -99 (`NET_E_ADDR`) si la IP del socket no es la de la zona del que llama.
  Antes de RED-05 recv y accept no lo miraban (un socket solo tenía un dueño, y
  la entrega ya lo cubría).

**Candados.** `fork` toma ahora `LK_ZONE | LK_NET | LK_CON` (antes `LK_ZONE |
LK_CON`): suma referencias en las tablas de sockets, como las syscalls 12..22.
Todo cambio de las tablas y de las cuentas se hace con IF en 0.

**`net socks`** (con `LK_NET`; también con zonas en segundo plano), con IF en
0:

    net socks udp used=U refs=R fds=F bad=B tcp held=H refs=R fds=F orphan=O bad=B max=6 dup=D unref=N forkfail=E

`used`: sockets UDP abiertos; `held`: TCB con algún fd; `orphan`: TCB vivos sin
fd (cerrando, TIME_WAIT, hijos sin `accept`); `refs`: la suma de las cuentas;
`fds`: entradas de fd ocupadas (procesos y kernel). `bad` cuenta lo que no
cierra y tiene que ser 0: una cuenta distinta del número de fd que la apuntan,
un fd a un socket libre, `tc_own` sin cuenta o al revés. Sin procesos vivos y
sin fugas: `used=0 refs=0 fds=0 held=0` (los `orphan` en TIME_WAIT se van
solos a los 200 ticks). `dup` son las referencias que sumó fork, `unref` los
close que quitaron una referencia sin cerrar el socket (también los de la
reversión de un fork fallido) y `forkfail` los fork que dieron -45. `udp test`
y `tcp test` no cambian esos contadores.

**Pruebas sin dispositivo.** `udp test` (`udp_selftest_ref`, chequeos 110..127)
y `tcp test` (`tcp_st_ref`, chequeos 210..230, línea `tcp test ref ok`) con los
dueños del kernel como padre e hijo: fork con dos referencias y el mismo fd,
close del padre sin cerrar (UDP sigue recibiendo; TCP sigue ESTABLISHED, sin
FIN), close del hijo de un escuchador que el padre sigue usando, datos leídos
por el fd heredado, FIN solo en el último close, el tope (-45 sin tocar nada y
deshaciendo la referencia ya sumada al primer socket) y release.

**Programas** (`src/user/`, AXE2 del compilador; `net plant` los escribe):

| Programa | Qué hace |
|---|---|
| `rsrv` | servidor TCP clásico en el 7300: `accept` + `fork` por cliente (6). El hijo cierra el escuchador heredado (`close=0`, luego `accept=-9`), lee una línea, contesta `r05 k=<k> <línea>` y cierra; el padre cierra su referencia a la conexión (`close=0`, luego `recv=-9`), recoge con `wait(-1, 1)` y vuelve a `accept`. Al final `relisten=0` |
| `rudp` | UDP 7310 en padre e hijo: el hijo recibe, contesta y cierra, y el padre sigue recibiendo por el mismo socket; en el 7311 el padre cierra primero (`bind2=-98` mientras el hijo lo tiene) y el hijo sigue; libre (`rebind=0`) solo con los dos cerrados |
| `rciclo` | 24 ciclos de `fork` con el UDP 7320 y el TCP 7321 abiertos (el hijo cierra, sale sin cerrar, muere por un `#PF` o hace exec de `fhijo`; el padre cierra antes o después de `wait`); cada ciclo los reabre con el fd 0. Luego los 4 + 4 fd y el tope: con el escuchador en 6 referencias fork da -45 y la referencia del UDP que ya había sumado se deshace (`rollback=0`) |
| `rzona` | `accept` + `fork` en el 7350 dentro de una zona con IP exclusiva: el hijo tiene la IP de la zona (bind con la de la global -99, sin IP 0) y contesta `zr k=<k> <línea>` |
| `rsalta` | el hijo de un proceso de la global pasa a una zona con la syscall 9 con el UDP 7360 heredado: recv y send -99 y nada se entrega al 7360 mientras lo tiene; después el padre recibe lo nuevo |

**Qué no hace.** `dup`/`dup2`, `close-on-exec`, pasar un fd a un proceso que no
es hijo, `shutdown` a medias, ni una cola de `accept` por dueño (los que
esperan en el mismo escuchador compiten: el primero que vuelve a ejecutar
`accept` se lleva la conexión). El tope de 6 vale por socket: un servidor cuyos
hijos se quedan con el escuchador abierto puede tener hasta 5 hijos vivos a la
vez con él. Sigue habiendo 8 sockets UDP y 8 TCB en total, y 8 ranuras de
proceso.

**Lo que no es de RED-05 y se vio en la prueba.** La syscall 9 cambia
`proc_zone` sin pasar la cuenta de procesos (`zone_nproc`) de la global a la
zona («no toca el tope», `docs/zonas.md`); al terminar, `release_proc` descuenta
en la zona nueva, así que la global queda con uno de más hasta el próximo
arranque. No se cambió: es el comportamiento documentado de la 9, y `rsalta` es
lo último que corre en su arranque.

### Prueba: `tests/qemu_red05_test.sh`

`make qemu-red05-test`, y en `make qemu-test` después de RED-04. Un arranque de
QEMU con `hostfwd` TCP y UDP a `10.0.2.15` y a `10.0.2.25` (la zona `zr`, con
`zone net`, `zone fork` y `zone ip zr 10.0.2.25`) y `filter-dump`. Los clientes
son `socat` y, para tener tres conexiones abiertas a la vez, `/dev/tcp` de
bash.

| Parte | Qué exige |
|---|---|
| (a) | `udp test ok`, `tcp test ref ok` y `tcp test ok`; `net socks` todo en 0, `max=6` |
| (b) `rsrv` | 3 clientes seguidos con su respuesta exacta; 3 conectados a la vez antes de mandar nada (los 3 hijos vivos, ninguno terminado), contestados en orden inverso: tras el tercero terminó 1 hijo, tras el segundo 2; cada respuesta de un hijo distinto. Por hijo `close=0 accept=-9` y `n=3 tx=11 close=0`, por el padre `close=0 recv=-9`, códigos 1..6 en `wait`; `relisten=0 done=6`; `net socks` sin fd ni referencias, `dup=12 unref=12` |
| (c) `rudp` | `hijo:uno` y después `padre:dos` por el socket que el hijo cerró; `bind2=-98` con el padre cerrado y el hijo vivo, `hijo2:cuatro`, `rebind=0` y `rebind2=0`; el 7310 ya no contesta |
| (d) `rciclo` | `ciclos=24 c10=6 c11=6 c270=6 c0=6`, `slots udp=4 tcp=4`, `forklim=-45 close=0 rollback=0`, `lim hijos=5 c20=5 close=0 relisten=0`, 6 `fhijo ok`; `net socks` en 0 y `forkfail=1` |
| (e) `rzona` | `listen=0 global=-99`; el 7350 de la global no contesta; `zr k=1 z1` y `zr k=2 z2`; por hijo `global=-99 bind=0 close=0 n=3 tx=10 cclose=0` |
| (f) `rsalta` | `hijo zona=<id de zr> recv=-99 send=-99 bind=1 rx=3 fin=1`; nadie contesta `fuga`; `padre:dos` y `resto=-11` (la `fuga` no quedó en la cola); `net ip drop` +3 (recv, send y la entrega) |
| (g) pcap | lo que sale del 7350 con datos sale de `10.0.2.25`; de `10.0.2.15:7350` solo el RST al cliente que probó la global; el 7300 y el 7360 desde `10.0.2.15` |

Después de cada parte, `net socks` con `used=0 refs=0 fds=0 bad=0` y `held=0
refs=0 fds=0 bad=0`.

Contra la base `5237a0a` la prueba falla (`net plant` y `net socks` dan `net
fail arg`, `tcp test` no tiene `ref`; salida 1). Para ver también el
comportamiento, en una corrida aparte se plantaron los programas con la imagen
de RED-05 y se arrancó la base sobre ese disco: los hijos reciben -9 en todo fd
heredado (`rsrv hijo k=1 close=-9 accept=-9`, `rudp hijo recv=-9`), el
`close` del padre corta la conexión (los clientes no reciben nada), el 7311 queda
libre con el hijo vivo (`bind2=0`) y el fork del tope sale bien (`forklim=46`)
(`docs/red05-base-comportamiento.log`).

## Prueba

`make qemu-test` arranca con `-nic none -netdev user,id=n0 -device
e1000,netdev=n0`. Si el monitor no muestra esa red, el script falla
al tiro.

| Línea | Qué pasó |
|---|---|
| `net arp ok` | llegó el ARP reply de `10.0.2.2` |
| `net ping ok` | llegó el ICMP echo reply de la puerta |
| `net drop ok` | una trama con total IP de 200 y buffer de 48 se descartó |
| `net fail pci` | no apareció el 82540 |
| `net arp fail` | no hubo reply dentro del tope |
| `net ping fail` | el ARP anduvo y el echo no |
| `net drop fail` | el parser aceptó la trama mala |
| `net irq ok` | el ARP reply y el echo reply los atendió la interrupción, sin sondeo |
| `net irq fail ...` | `irqs isr poll` no cumplen; `net irq fail line` si la línea no sirve |

### RD-01: `tests/qemu_udp_test.sh`

`make qemu-test` lo corre después del shell, y `make qemu-udp-test` solo
a él. Arranca QEMU con `-netdev user,id=n0,hostfwd=udp:127.0.0.1:P-:7777`
(P al azar entre 20000 y 49999; si está ocupado, otro) y un disco de datos
nuevo. Habla con el invitado desde socat. `UDP_PCAP=ruta` guarda la captura
(`filter-dump`).

| Paso | Qué exige |
|---|---|
| `net` | `net arp ok`, `net ping ok`, `net irq ok`, `net drop ok` |
| `udp test` | `udp test ok`: vector a mano (checksum `0x5C2D`), checksum malo y largo UDP malo descartados, checksum 0 aceptado, puerto sin socket, cola llena, trama de envío con el mismo `0x5C2D`, punteros del kernel/MMIO/código/fuera de rango rechazados |
| `net up`, `exec udpeco` | `udp ptr denied` (8 intentos con punteros malos dan -14 en las syscalls reales), `udp listen`; socat manda `hola copihue` y lee de vuelta lo mismo; `udp echo ok` |
| `net stat` | `isr >= 2` y `poll == 0` |
| datagrama a otro puerto | `nosock` sube exactamente 1 |
| `zone exec n udpeco` | `udp denied`; `niega >= 1`; no llegó a las pruebas de punteros |
| `zone net m` y `zone exec m udpeco` | eco idéntico dentro de la zona |
| `exec udpeco` otra vez | el puerto 7777 se liberó al morir el proceso; eco |
| `exec2 udpeco udpdos` | tres datagramas juntos (7777, 7781, 7782); cada uno vuelve idéntico; `blk` sube >= 2 y `woke` >= 1 |
| `exec udpwait` | `udp timeout ok`; `udp wake ok` con «despierta» enviado al ver `udp sleep`; ráfaga de 64 en orden: `udp burst n=64`, `udp burst ok`; `udp stat`: `rx` +65, `full` +0, `bad` +0, `tmo` +3 o más; `net stat`: `mpc 0` |
| datagrama al 7999 (sin socket) | `nosock` +1, `unr` +1, y en el pcap un ICMP 3/3 de `10.0.2.15` a `10.0.2.2` con el puerto 7999 en el UDP original (bytes, y con `tcpdump -vv` si está: `udp port 7999 unreachable` sin checksum malo) |
| `net hold 150` | 40 datagramas al 7999 con el chip enmascarado: `ring >= 31`; `nosock + mpc == 40`; `unr + unrdrop == nosock` |
| `net down`, `echo vivo` | el shell sigue |

Qué probó cada cosa y qué no:

- La ráfaga de 64 sin `net hold` **no** llenó el anillo: la interrupción
  lo vacía al vuelo (`rxo 0`, `mpc 0`). Sirve para la cola de 64 por
  socket y el orden. El desborde del anillo solo se produjo con `net hold`.
- Con el anillo lleno, QEMU 11.1.3 **sí pierde tramas**: en la corrida de
  este informe, de 40 datagramas el invitado atendió 32 y `mpc` dio 8.
  No se evita; se contabiliza (`mpc`) y la prueba exige que
  `nosock + mpc` sea exacto. Con interrupciones armadas no se vio pérdida.
- El port-unreachable se ve en la captura (`filter-dump`), no en el socket
  del host: slirp no devuelve el ICMP del invitado al emisor. No se probó
  `ECONNREFUSED` en el host.
- Con `exec2` los dos procesos corren en la zona 0. No se probó `exec2`
  dentro de una zona.
- Nunca se probaron más de dos procesos (hay dos ranuras).

Con socat, `nosock` subió 2 por un solo `nadie` (con bash subió 1). Se
supone que socat manda además un datagrama vacío al ver el fin de su
entrada; no se verificó en la captura. Por eso el chequeo de `nosock` usa
`/dev/udp` de bash (un solo datagrama). La prueba de RD-01b también usa
`/dev/udp` para la ráfaga y el unreachable, y arranca QEMU con cinco
`hostfwd` (HPORT..HPORT+4 hacia 7777, 7781, 7782, 7790 y 7999) y un
`filter-dump` siempre prendido (`UDP_PCAP=ruta` lo conserva).

### RD-02: `tests/qemu_tcp_test.sh`

`make qemu-test` lo corre después de la prueba de UDP, y `make
qemu-tcp-test` solo a él. QEMU arranca con `hostfwd=tcp:127.0.0.1:P-:7001`
(eco), `hostfwd=tcp:127.0.0.1:P+1-:7999` (sin socket),
`guestfwd=tcp:10.0.2.100:7100-cmd:socat - TCP:127.0.0.1:P+100` (el
invitado conecta al host) y un `filter-dump` (`TCP_PCAP=ruta` lo conserva).
P sale de `$RANDOM`.

| Paso | Qué exige |
|---|---|
| `net`, `tcp test` | `net irq ok`; `tcp test ok`: sin dispositivo (trama inyectada por `net_frame`, salida en seco en `tcp_last`): vuelta de 32 bits en la secuencia; SYN, SYN\|ACK con MSS 1460 y checksum válido, ACK; checksum malo descartado (`bad`); datos, duplicado y adelantado (ACK sin cambio, `dup`); lectura y envío; retransmisión: a 40 ticks no, a 60 sí, el RTO pasa de 50 a 100 y vuelve a 50 con el ACK; FIN del par, `recv` 0, `close`, LAST_ACK; RST\|ACK y RST para SYN y ACK a un puerto cerrado, un RST no se contesta; connect activo, RST en SYN_SENT (`-111`) y en ESTABLISHED (`-104`); cierre activo FIN_WAIT_1 → 2 → TIME_WAIT → libre a los 200 ticks; `close` con datos sin leer manda RST; ventana: 100 segmentos de 200 bytes sin leer llenan 4096 y la ventana anunciada es 0; al final 0 TCB ocupados |
| `fs format`, `tcp plant`, `net up` | `tcp stat` con `used 0` |
| (a) `exec tcpeco` | `tcp ptr denied` (9 punteros malos dan -14); socat envía 64 KiB de `/dev/urandom` por `hostfwd` y lee de vuelta: `cmp` idéntico; el invitado cuenta `n=65536` y la misma suma de bytes que calcula el host (`od`+`awk`); el FIN de socat llega al servidor (recv 0) y el servidor cierra |
| (a) segunda conexión | `adios` vuelve idéntico y socat termina porque el invitado cerró primero; `tcp echo2 ok`, `tcp srv done`; `est` = 2 |
| ISN | en el pcap, los dos SYN\|ACK desde el 7001 (puerto `0x1B59`, offset 6, flags `0x12`) llevan números distintos y mayores que 65535 |
| (b) `exec tcpcli` | socat del host escucha en P+100; el invitado conecta (guestfwd), imprime `tcp pause`; la prueba hace `set_link n0 off` 2,4 s y `on`; el cliente manda 3000 bytes durante el corte; `retx` sube >= 1; el host recibe 3000 bytes con la misma suma que imprimió el invitado; recibe «respuesta» y el EOF; `connect` a 10.0.2.2:1 da -111 (`rstin` +1) |
| (c) RST | socat del host conecta a P+1 (invitado 7999, sin socket): `rstout` +1 y en el pcap un segmento desde el puerto 7999 con `seq 0`, offset 5 y flags `0x14`; con `tcpdump`, `Flags [R.]` y sin checksum malo |
| (d) zonas | `zone exec n tcpeco` (sin red): `tcp denied`, `niega >= 1`, no llega a las pruebas de punteros; `zone net m` y `zone exec m tcpeco`: dos ecos idénticos |
| (e) fugas | `tcp stat` llega a `used 0`, `lst 0`, `tw 0`, con `bad 0` y `giveup 0`; todos los procesos liberan las mismas páginas (`freed=7` desde EX-04: la pila AXE1 tiene página propia); `net down` deja 0 TCB y el shell sigue |

Qué probó cada cosa y qué no:

- El corte de enlace con `set_link n0 off` descarta los dos sentidos: el
  invitado perdió sus envíos y los retransmitió; el host (slirp) tiene su
  propio TCP y también retransmite. La prueba mide solo `retx` del invitado.
  No se probó pérdida de un solo segmento en medio de una ráfaga, ni
  reordenamiento, ni duplicados de la red: eso solo lo ejerce `tcp test`.
- El eco de 64 KiB con ventana de 4096 pasa por muchos ACK y ventanas
  (corrida de referencia, tras las dos conexiones: `rx 76 tx 164 retx 0 dup
  2`; en otra corrida `dup 0`; sin retransmisiones, y 0 a 2 segmentos repetidos o adelantados que
  el invitado descartó con ACK; no se investigó cuáles fueron). El
  descarte de segmentos adelantados con pérdida real solo está probado sin
  dispositivo.
- El RST del puerto cerrado sale por el chip y se ve en el pcap; el host no
  lo observa como `ECONNREFUSED` (slirp ya aceptó la conexión del host). El
  rechazo que sí llega al invitado es el de `tcpcli` hacia 10.0.2.2:1.
- (RD-02; `exec2`, conexiones simultáneas y agotamiento de bloques se
  probaron en RD-03, ver abajo.) Con `exec2` en zonas no se probó TCP. Las
  ranuras de proceso siguen siendo dos: no hizo falta subirlas.
- El ISN es aleatorio pero con poca entropía (ver «TCP»).

### RD-03: más de `tests/qemu_tcp_test.sh`

Mismo QEMU y mismo script; agrega `hostfwd` al 7002 (P+2), 7003 (P+3) y 7004
(P+4) del invitado. Los pasos nuevos van entre el eco de RD-02 y la prueba de
`tcpcli`:

| Paso | Qué exige |
|---|---|
| `tcp test` | además de `tcp test ok`, las líneas `tcp test ooo ok`, `rtt ok`, `cc ok`, `full ok` y `fault ok` (ver «TCP endurecido») |
| (a) `exec2 tcpmulti tcpmulti` | cuatro `socat` a la vez (2 al 7001, 2 al 7002 del invitado), cada uno con 64 KiB distintos de `/dev/urandom`: las 4 salidas son idénticas a su entrada (`cmp`); las sumas de bytes que cuenta el invitado, por servidor, son las del host; `tcp multi done` de los dos y `exec2 ok`; `peak >= 6` (4 conexiones y 2 escuchadores ocupando bloques a la vez) |
| (b) pérdida | `tcp fault rxdrop 6 2` y `tcp fault txdrop 9 1`, `exec tcpeco`, 64 KiB desde socat: el eco vuelve idéntico (`cmp`), el invitado cuenta n=65536 y la suma del host, `fdrop` sube exactamente 3 y `retx` sube al menos 1; segunda conexión con `adios` |
| (c) reordenamiento | `tcp fault swap 5`, `exec tcpeco`, 64 KiB: eco idéntico, `fswap` sube exactamente 1 |
| (d) agotamiento | `exec tcphog`; cinco conexiones del host que quedan abiertas 3 s (3 al 7003 y 2 al 7004) y una sexta al 7004: `peak = 8`, `full` sube >= 1, `rstout` sube, en el pcap hay un RST\|ACK con `seq 0` desde el puerto 7004, y al terminar el acaparador `used = 0` |
| (e) | `used 0`, `lst 0`, `tw 0`, `bad 0` y `giveup 0` al final, como en RD-02 |

Los conteos de la zona (`tcp ptr denied`, `tcp listen`) pasaron a compararse
con la línea base, porque ahora hay más ejecuciones de `tcpeco`.

Qué probó cada cosa y qué no:

- (a) son dos procesos de anillo 3 con 2 conexiones a la vez cada uno: no se
  probaron 3 por proceso (el tope de fd es 4 y uno es el escuchador). Los
  servidores usan un hilo y sondean; no hay `poll`/`select`.
- (b) y (c): la pérdida y el reordenamiento los hace el `tcp fault` dentro
  del TCP del invitado, no la red (ver «TCP endurecido»). En las corridas de
  este informe la recuperación fue siempre por el timer de retransmisión
  (`fast 0`) del invitado (retx +1 en la corrida de referencia); no se
  investigó qué hizo slirp. En (b) se encolaron 2 a 3 segmentos
  adelantados (`ooo`), en (c) uno; no se exige un mínimo de `ooo` porque
  depende de cuántos segmentos manda slirp seguidos, y la reconstrucción
  exacta de segmentos desordenados la prueba `tcp test`, no QEMU.
- (d): la sexta conexión se rechaza con RST|ACK; el host no lo ve como error
  (slirp ya había aceptado la conexión del host). Se prueba que no hay fuga
  porque `used` vuelve a 0 y las pruebas de zona que siguen vuelven a abrir
  puertos; `tcphog` termina solo por su plazo, no por una señal del host.
- Las corridas de referencia de `tcp stat` al final dieron, con todo
  lo anterior: `ooo 3 oodrop 0 fast 0 rtos 4 full 1 bklog 0 recyc 0 peak 8
  fdrop 3 fswap 1 giveup 0 bad 0`.

### EX-04: retransmisión rápida con pérdida real, `tests/qemu_fast_test.sh`

La retransmisión rápida (3 ACK repetidos, RFC 5681 / 6582) ya estaba escrita
y probada sin dispositivo (`tcp test cc`), pero en QEMU el invitado siempre se
recuperaba por timeout. `tcpsnd` (`src/user/tcpsnd.lap`, escrito por `tcp
plant`) escucha en el 7005, acepta y manda 32768 bytes en 128 trozos de 256
(byte i = `(i*7+3) & 255`), cierra y vuelve. Trozos chicos porque el búfer de
envío es de 4096 bytes: con 256 caben 16 segmentos en vuelo, y uno perdido deja
muchos ACK repetidos; con segmentos de 1460 caben 3 y a lo más 2 repetidos.

La prueba (QEMU propio, `hostfwd` del host al 7005 y captura `filter-dump`):

1. `tcp stat` parte con `fast 0 rtos 0 retx 0`; `trace on tcp-retx`.
2. `tcp fault txdrop 20 1`: el TCP del invitado se come el segmento con datos
   número 20 que manda. Lo que sigue lo hace slirp: recibe los siguientes fuera
   de orden y contesta un ACK repetido por cada uno.
3. `exec tcpsnd` y un `socat -u` del host lee hasta el FIN.

Se exige: 32768 bytes en orden y completos (patrón byte a byte y misma suma que
contó el invitado); `fdrop +1`, **`fast +1`, `rtos +0`, `retx +1`**; un solo
evento `tcp-retx` con `b 0` (`tc_nre`: un vencimiento del timer lo sube antes
de reenviar, la retransmisión rápida no); y, si hay `tcpdump`, en la captura un
ack que el host repite 3 veces (más el original) y el segmento con ese número
de secuencia reenviado después del tercero.

Se verificó con una mutación: con la condición `tc_dupn[t] == 3` cambiada a
`== 99` la prueba falla con `fast 0 -> 0 (rtos 0 -> 1, retx 0 -> 1)`. Corridas
reales: ver `patches/RESUMEN.md` (6 con `-icount shift=7` y 6 sin icount).
`make qemu-stab-test` la repite junto con las baterías de ataques.

### WEB: servidor HTTP, `tests/qemu_http_test.sh`

QEMU propio, `hostfwd` de un puerto del host al 80. `fs format`, `tcp plant`,
`net up`, `exec httpd`; después todo lo hace el host con `curl -0` y `socat`:

| Paso | Qué se exige |
|---|---|
| (a) `GET /` | 200, `text/html; charset=utf-8`, `Content-Length` igual a los bytes del cuerpo, `<h1>LapageriaOS</h1>` y el lema exacto `LapageriaOS: Seguro por diseño. Observable. Escrito por un copihue.` |
| (b) bordes | `HEAD /` con el mismo `Content-Length` y 0 bytes de cuerpo; `/nada` 404; `POST` 501 con `Allow: GET, HEAD`; 400 para `HOLA`, `HTTP/2.0`, ruta sin `/` y 3000 bytes sin línea en blanco; `/?a=1` con `\n\n` da 200; una conexión que no manda nada no recibe respuesta, se cierra a los 5 s y el `GET` que esperaba en la cola se atiende |
| (c) `/estado` | dos lecturas con 2 s del host: `ticks` avanza entre 100 y 600 (se vio 202), `segundos` = `ticks / 100`, `mem_libre_kib` = 4 × páginas, la memoria libre es igual en las dos, `zona_ticks_cobrados` no baja ni pasa de `ticks`, `peticiones` = respuestas que vio el host |
| (d) carga y salida | 20 `GET /estado?i=N` seguidos dan 200; a los 60 s sin conexiones `httpd fin peticiones=32` (las que contó el host), `exec ok`, `exit ... freed=14` (10 antes de HTTP-02, 13 antes de HTTP-03: el texto de httpd pasa a 5 páginas), `tcp stat` con `used 0 lst 0 bad 0` |
| (e) zona | `zone create w 16`, `zone net w`, `zone exec w httpd`: `/` da 200, `/estado` 503 con `syscall 7 = -13`, la zona termina con `niega` > 0 y `pag=0` |

La memoria libre se cruza con la del arranque (`pmm free=` del registro):
arranque 31456 = `/estado` 31408 + 14 de httpd + 34 (HTTP-03; 31417, 13 y 26
antes). Los 34 son los 26 que tomaron `fs format`, `tcp plant` y `net up` y 8
del hijo que contesta `/estado` (sus tablas y las páginas que ya copió por
COW). Salió igual en las corridas; la prueba lo imprime pero solo exige que no
sea negativo. Dura unos 2 min 15 s (dos esperas de 60 s).

### HTTP-02: `/www`, `/zonas` y `/fs`, `tests/qemu_http02_test.sh`

QEMU propio, `hostfwd` al 80. Desde el shell, antes de `exec httpd`:
`/www/index.html`, `/www/hola.txt`, `/www/sub/a.txt`, `/www/roto.txt`,
archivos «sombra» `/www/zonas`, `/www/fs` y `/www/estado`, un secreto en
`/etc/zonas`, `fs snap s1` y `zone create w 16`; `fs stat` y `zone ls` dan
los valores esperados y al final `fs corrupt /www/roto.txt`.

| Paso | Qué se exige |
|---|---|
| (a) | `GET /` sirve `/www/index.html` exacto (200, `text/html`); `HEAD /` misma cabecera, sin cuerpo |
| (b) | `/hola.txt` y `/sub/a.txt`: 200, `text/plain`, contenido exacto |
| (c) | `/zonas`: `zonas_vivas 2`, la global y `zona 1 w ... pag=0/16 ...` con los `proc` de `zone ls`; `/fs`: total, usados, libres y snaps iguales a `fs stat`, y `snap s1`; `/estado` con ticks. Ninguno es el archivo sombra |
| (d) | `/noexiste`, `/etc/zonas` (existe, pero fuera de `/www`), `/sub/noexiste.txt`, `/hola.txt/x`: 404; `/sub`: 403; `/roto.txt`: 500 sin su contenido |
| (e) | 26 rutas malas en crudo (`/../etc/zonas`, `/..`, `/www/../etc/zonas`, `//`, `/./hola.txt`, `/sub//a.txt`, `/sub/`, `\`, `%2e%2e`, `?` y `#` en un archivo, control, NUL, `0x7f`, UTF-8, 64 bytes, nombre de 16, `~`, `;`, `:`...): todas 400, sin el secreto ni contenido de `/www` |
| (f) | `httpd fin peticiones=40`; `lock`: todo libre, `viejos=0 bug=0 desorden=0` |
| (g) | `zone exec w httpd` (zona de `zone create`, sin la 33): `/hola.txt` 403 sin contenido, `/` la página con el lema, `/zonas` y `/fs` 403; `niega` >= 4, `pag=0` |
| (h) | zona `ww` con manifiesto `syscalls=...,33`, `ip=10.0.2.16`, `zone boot ww bg` (otro `hostfwd`): `/hola.txt` es el de `/zonas/ww/www`, `/index.html` y `/sub/a.txt` (globales) 404, `/` la página con el lema, `/zonas` y `/fs` 403, `..` y `//` 400; `zone halt` con `pag=0`, `lock` limpio, `tcp stat used 0` |

Contra la base `a33aacb` (imagen armada antes de los cambios) falla en (a):
`GET /` da la página fija, no `/www/index.html` (salida 1). Dura unos 3 min
(dos esperas de 60 s).

### HTTP-03: `accept()` + `fork()`, `tests/qemu_http03_test.sh`

QEMU propio con tres `hostfwd`: al 80 del invitado (`exec httpd`, zona
global), al 80 de 10.0.2.16 (zona hz) y al 80 de 10.0.2.17 (zona hq). Desde el
shell: `/www/index.html`, `/www/hola.txt`, `/www/sub/a.txt`, un secreto en
`/etc/zonas`, `tcp plant`, `net up`, y `fork plant` + `exec fwait` (el primer
proceso del arranque toma para siempre la PDPT y la PD compartidas de la mitad
del kernel, 2 marcos, `shared_init`); después `ps` vacío y `fork cow` da los
marcos libres F0.

| Paso | Qué se exige |
|---|---|
| (a) | un cliente lento manda solo `GET /hola.txt HTTP/1.0\r\n` y retiene la conexión 4 s; mientras tanto `curl --max-time 2` pide `/`, `/zonas` y `/hola.txt`: 200 con el cuerpo exacto (`/zonas`: `zonas_vivas 1` y la línea de la global), y el lento sigue retenido sin respuesta; después completa la petición y recibe 200 con `/hola.txt` exacto |
| (b) | 6 `curl` a la vez (`/`, `/hola.txt`, `/sub/a.txt`) y una conexión muda: los 6 dan 200 con el cuerpo exacto; la muda se cierra sin respuesta |
| (c) | `/../etc/zonas`, `/..`, `/%2e%2e/etc/zonas`, `/a\b`, `//`, `/sub//a.txt`, `/hola.txt?x=1`, `/.hola`: 400 sin contenido; `/sub` 403; `/noexiste` y `/etc/zonas` 404 sin el secreto; `POST` 501 con `Allow`; `HEAD /` sin cuerpo |
| (d) | `/estado`: `mem_libre_paginas` igual que antes de (a) (31408 y 31408: ningún marco de los hijos ni de sus copias COW quedó tomado) y `peticiones` = las respuestas que vio el host (25) |
| (e) | `httpd hijos fork=26 recogidos=26 vivos=0 max=3 mudos=1 muertos=0 en-linea=0 forkfail=0`, `httpd fin peticiones=25`, `exec ok`; `ps` sin procesos ni zombis; `net socks` en cero (`bad=0`); `fork cow` con los mismos `free` (31430) y `shared=0` que antes de `exec`; `lock` limpio; `tcp stat used 0` |
| (f) | zona hz (`program=httpd mem=96 procs=6 ip=10.0.2.16`, `syscalls=...,29,31,33`, `zone boot hz bg`): `httpd modo fork tope=4`; cliente lento retenido mientras `/hola.txt` (el de `/zonas/hz/www`) y `/` dan 200; ráfaga de 6: 200; después, desde el shell, `ps` con un solo proceso (`ps 0 pid=1 zona=1 estado=duerme`) y ningún zombi, `net socks` con solo el escuchador (`tcp held=1 refs=1 fds=1`, `bad=0`); `zone halt hz` con `pag=0`, `ps` vacío, `net socks` en cero, `fork cow free` igual que antes de `zone boot`, `lock` limpio |
| (g) | zona hq (la 29 y la 31, pero `procs=1`): `fork` da -43 (`FORK_E_NPROC`) dos veces, `httpd fork -43 en linea`, y las dos peticiones dan 200 con el cuerpo exacto; `zone halt hq` con `pag=0`, `net socks` en cero, `lock` limpio, `tcp stat used 0` |

Contra la base `8707278` (worktree temporal compilado con el mismo binario de
Copihue, borrado después) **falla** en (a), salida 1: `FAIL: GET /: curl no
terminó en 2 s (rc=28)`; el segundo cliente queda detrás del lento
(`docs/http03-vs-base-8707278.log`). En `http-03` **pasa**: 8 `ok`
(`docs/http03-vs-http-03.log`). Dura unos 2 min 30 s (una espera de 60 s).

### RED-04: `tests/qemu_red04_test.sh`

QEMU propio con e1000, slirp, `hostfwd` al 80 de 10.0.2.16 (zona wa) y de
10.0.2.17 (zona wb), y `filter-dump`. Las dos zonas corren httpd en segundo
plano mientras el host les pide páginas:

| Paso | Qué se exige |
|---|---|
| (a) | `net ping`, `net arp`, `net stat`, `udp stat`, `tcp stat`, `udp plant` y `rep 20 net ping;net arp;net stat;tcp stat;udp stat` sin `shell busy` ni `fail`: 20 + 20 `ok`. Las páginas llegan con el sitio de su zona, ninguna cruzada ni colgada |
| (b) | `net`, `net up`, `net down`, `net hold`, `udp test`, `tcp test`, `tcp fault`: `shell busy`, y el chip sigue prendido |
| (c) | `lock hold net 150` con tráfico: `espera >= 1`, `parks >= 1`; las páginas pedidas durante el hold llegan después; `lock` todo libre, `viejos=0 bug=0 desorden=0` |
| (d) | `lock hold net 200 zone halt wa` con el httpd de wa esperando `LK_NET`: halted `pag=0`, `esperas-muertas` crece, wb sigue contestando y wa no |
| (e) | `lock run net 100 zone boot zr bg`: zred espera `LK_NET` en su primer bind, sigue al soltarlo (su primera línea sale después de `fin`), con los resultados de su IP (-98, -99 en las de las otras zonas), y sale con `estado=exited pag=0` |
| (f) | `zone bg fin` sin fuga; `lock` todo libre, `pausas >= 22`; `net live` igual a los `ok` del serial; `trace count`: `net-tx >= tcp tx + ping + arp` y `net-rx >= ping + arp`; en el pcap el eco ICMP 10.0.2.15 <-> 10.0.2.2 y el TCP del 80 solo desde 10.0.2.16 y 10.0.2.17 |

Contra la base `1e23eeb` la prueba falla en (a): `net ping` con zonas en
segundo plano da `shell busy: zonas en segundo plano`.

El host pide las páginas con 0,1 s entre una y otra. Sin esa pausa, dos
clientes seguidos llenan los 8 TCB (las conexiones que cierra httpd quedan en
FIN_WAIT/TIME_WAIT). Un SYN sin bloque libre recibe RST|ACK (`tcp stat full`),
y curl da 52 o 56. Eso pasa igual en la base y no es de RED-04. La prueba
admite solo ese error, y solo si `full` creció. Un plazo vencido (curl 28), es
decir un cuelgue, o una página de otra zona es FAIL.
