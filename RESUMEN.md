# DTRACE-01: primera etapa de observabilidad estilo DTrace

Rama `dtrace-01`, desde `a718acf` (main, PR 81: planificador apropiativo,
pin de Copihue v0.45.29). Sin push ni PR. Pin de Copihue sin cambios.

## Paso 0: inventario (cómo estaba en `a718acf`)

- **Sondas.** 20 sondas estáticas en `src/kernel/copihue/trace.lap` (OB-01):
  0 sys-enter, 1 sys-exit, 2 switch, 3 pf, 4 pit, 5 pg-alloc, 6 pg-free,
  7 blk-read, 8 blk-write, 9 net-rx, 10 net-tx, 11 irq-kbd, 12 irq-net,
  13 udp-rx, 14 udp-tx, 15 tcp-state, 16 tcp-retx, 17 tcp-rst,
  18 zone-switch, 19 zone-deny. Cada llamador mira `tr_en[id]` (un `i64`) y
  solo si está en 1 llama a `trace_hit(id, pid, a, b)` o a `trace_hit_z`
  (zona explícita). `trace_hit` pone pid y zona en 0 si `sched_on == 0`.
  No había interruptor maestro: cada sonda se prendía sola.
- **sys-enter/sys-exit** (`sys_user`, `usermode.lap`): a = número de syscall,
  b = primer argumento (entrada) o resultado (salida). yield, exit, un exec
  que sale bien y un wait que duerme no dejan salida.
- **switch** (`switch_to`, `sched.lap`): pid y zona = el que sale, a = pid
  que sale, b = pid que entra (la zona que entra no quedaba). Los pasos
  shell ↔ proceso con zonas en segundo plano (`bg_enter`, `bg_leave`) y la
  salida de un proceso a otro (`exit_current`) no dejaban `switch`.
- **Estados de zona** (`zman.lap`): `zone_st[z]` = `ZS_DEFINED` 1,
  `ZS_RUNNING` 2, `ZS_EXITED` 3, `ZS_HALTED` 4, `ZS_CPUSTOP` 5 (0 = sin
  manifiesto). Se asignaban directo en `zm_create`, `zm_start`, `zm_halt`,
  `zm_cpu_charge` (desde el PIT), `zm_last_gone` (`zone_release`, al irse el
  último proceso) y `zm_clear` (destroy). Ninguna sonda los veía.
- **Anillo.** 64 registros de 7 `i64` (`TrEv`: tick, id, pid, zona, a, b,
  tsc) en la `.bss`; `tr_head`, `tr_used` y un solo contador `tr_lost` que
  sumaba dos cosas: registros pisados por desborde y eventos perdidos por
  anidamiento (anillo tomado o pila de flags llena). Escritura y lectura con
  `trace_lock` (irq_save/cli, sin espera).
- **Dónde se filtraba.** Solo **al leer**: la syscall 24 `trace_read(buf, max,
  sel)` con un selector (sonda+1, zona+1, pid+1). Al grabar no había filtro:
  todo evento de una sonda prendida ocupaba lugar.
- **Syscalls.** 23 `trace_ctl` (op 0 set, 1 get, 2 clear, 3 info
  `usados | perdidos << 8`, 4 nprobes, 5 name) y 24 `trace_read`. -22, -14,
  -16.
- **Qué veía una zona.** La máscara de una zona nueva no tiene 23 ni 24
  (`zone_gate` da -1 y `zone-deny` b 1). Con `zone trace` (o `syscalls=23,24`
  en un manifiesto) una zona podía leer con la 24 los eventos **de su propia
  zona** (el kernel forzaba el selector de zona) y usar la 23 op 4 y 5; lo
  demás se negaba con **-1** (`zone_other_denied`), el mismo valor que una
  syscall fuera de la máscara, con `zone-deny` b 4.
- **Shell.** `trace ls|on <sonda>|off <sonda>|dump [n]|count|clear|plant` y
  `traza ...` (programa de anillo 3 `src/user/traza.lap`, 3927 B de código de
  4080).
- **Pruebas.** `tests/qemu_trace_test.sh` (OB-01, con `traza`),
  `tests/qemu_shell_test.sh` (líneas trace), `tests/qemu_zswitch_test.sh`
  (switch/zone-switch con `zone pair`), y además `tests/qemu_iso_test.sh`
  (par.lap lee su propia traza desde una zona, -1 al pedir otra) y
  `tests/qemu_axe2_test.sh` (atk2 'p' usa la 23 op 5 desde la zona k, con
  `zone trace k`, para probar punteros malos).
- **Otros.** `irq_timer` (`idt.lap`) deja `pit` y llama a `bg_tick` o a
  `timer_should_switch`. Códigos de fork -39..-44, exec -50..-58, wait
  -60..-65, zonas 30..67 (y -13, -42), red -99/-101. pid = ranura + 1 para
  `exec` y `zone boot`, `next_pid` (desde 9) para los hijos de fork.

### Línea base (`a718acf`)

`make all` y `make qemu-test` completo en este clon:

| | `a718acf` |
|---|---|
| `stage2.bin` | 2521 B (tope 4096) |
| `kernel.bin` | 744613 B |
| `.bss` | 997753 B |
| fin de imagen | `0x5a961e` (tope `0x800000`) |
| `make qemu-test` | **307 `ok`**, ningún `FAIL`, UEFI incluido |
