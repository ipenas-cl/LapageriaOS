# SHELL-PREEMPT: el shell se puede interrumpir por el PIT en comandos normales

Rama `shell-interrumpible`, desde `a718acf` (main, PR 81: planificador
apropiativo parcial, pin de Copihue v0.45.29). Sin push ni PR.

## Paso 0: inventario y línea base (cómo está en `a718acf`)

### Quién corre en anillo 0 y con qué IF

- **El shell** (`shell_run`, código de anillo 0, no es un proceso) corre con
  IF = 1. Con zonas en segundo plano (`bg_on`) `bg_tick` (`sched.lap`, desde
  `irq_timer`) solo lo saca dentro de una ventana (`shell_pre = 1`): la espera
  de una tecla (`bg_wait`, desde `kbd_getc`) y `spin`. Fuera de una ventana el
  PIT vuelve con `return 0` y los procesos esperan: es un candado grande. Por
  eso con `bg_on` solo se permiten comandos cortos (`bg_cmd_ok`).
- **Una syscall** corre entera con IF = 0 (SFMASK 0x200, `program_syscall`).
  Las que esperan (`udp_park`, `tcp_park`, `wait_park`) dejan un marco que
  vuelve a ejecutar el `syscall` y ceden la CPU; nunca quedan a medias. Las
  esperas con `sti; hlt` dentro de una syscall (`udp_recv`, `tcp_sleep`) solo
  pasan en primer plano.
- **Las IRQ** (PIT `irq_timer`, teclado `irq_kbd`, e1000 `irq_net`) corren con
  IF = 0. El PIT hace `tcp_tick` siempre y, con `bg_on`, `bg_tick`:
  `udp_tick`, `zcpu_tick` (que puede marcar `cputot` con `zm_cpu_charge`),
  `zm_cpu_reap` (retira procesos: imprime, libera páginas, sockets y cupos) y
  el cambio de contexto. La e1000 vacía el anillo (`net_rx_drain`): sockets,
  respuestas TCP/ARP y despertar procesos (4 -> 1).

### Estado global compartido

| Estado | Archivo | Lo escribe (contexto) | Si el PIT corta al shell a mitad (hoy no puede) |
|---|---|---|---|
| fs: `fs_super`, `fs_ib`, `fs_dt`, `fs_bl`, `fs_stk`, `mg_*`, bitmap e inodos en disco, `fs_buf`, `fs_big` | `fs.lap` | shell (`fs ...`, `zone create/boot`, `exec`, `*plant`); syscalls 6, 7 (archivos de zona), 30 (exec), 32 (zone_ctl boot) | una syscall 6/7 ve un directorio o un bitmap a medio escribir: fs corrupto |
| bloque: `blk_data/meta/raw`, `blk_dev`, puertos y estado ATA/AHCI | `blk.lap`, `ata.lap`, `ahci.lap` | los mismos, a través del fs; `disk`, `blk`, `ahci` | un comando ATA a medias (cada sector ya va con `irq_save` en `ata.lap`) o el búfer pisado |
| carga de programas: `exec_buf`, `exec_code`, `ex_*` (ranura 0) | `exec.lap` | shell (`zone boot`, `exec`), syscalls 30 y 32 | `zone boot` arma la imagen que cargó otra syscall |
| nombres: `fs_name`, `fs_name2`, `fs_path`, `fs_path2` | `fs.lap`/`shell.lap` | el shell al leer argumentos; `zm_load_prog` (syscall 32) | el shell abre otro nombre |
| `fs_sub`, `line`, `line_len`, `parse_pos` | `shell.lap` | solo el shell | — |
| tabla de zonas: `zone_live/cap/pages/hi/mask/nproc/maxproc/niega/fuga/name/st/prog/mcpu/cputot/kpend/ip/bg` | `zone.lap`, `zman.lap` | shell (`zone create/boot/halt/cpu/destroy`); syscalls 5 (zone_release), 8, 9, 25–27, 29–32; PIT (`zm_cpu_charge`, `zm_cpu_reap`) | una zona a medio crear que arranca la syscall 32; cupos y estados a medias |
| `zone_raw`, `zone_path`, `zone_io` | `zone.lap` | syscalls 6, 7, 27, 30, 32; shell (`zone ls`, `zone create`) | el shell imprime o crea otra ruta |
| tabla de procesos: `proc_state/pid/ksp/pml4/rsp0/sys/pages/npages/zone/ppid/xcode/lbuf/io/ihi/wlo/stk/uva/held` | `sched.lap`, `fork.lap` | shell (`zone boot/halt`, `ps`); syscalls 4, 5, 26, 29–32; PIT (cambio, `udp_tick` 4 -> 1, retiro); e1000 (4 -> 1) | el PIT elige una ranura a medio armar o a medio liberar (tablas devueltas al PMM): cuelgue; `fork` toma la ranura que eligió `zone boot` |
| planificador: `cur_i`, `saved_ksp`, `saved_cs`, `sched_on`, `q_used`, `shell_ksp`, `shell_cr3`, `idle_on`, `bg_on` | `sched.lap` | PIT, syscalls que ceden, `bg_*` | — (siempre con IF = 0) |
| `zcpu_q/use/tot/...` | `sched.lap` | PIT; shell (`zcpu_reset` en create/destroy, `zone cpu`) | contadores de una palabra |
| `charge_zone`, `build_zone`, `zone_errno` | `pmm.lap`, `zone.lap` | shell al armar (dentro de `irq_save`); syscalls 8, 29, 30, 32; `release_proc` | se le cobra a otra zona |
| PMM: `pmm_bitmap`, `pmm_given`, `pmm_free`, `pmm_last_err` | `pmm.lap` | shell (armado), syscalls 8/29/30/32/5, PIT (retiro), #PF de demanda | un marco entregado dos veces (`alloc_from` y `free_page` no apagan IF) |
| consola: `con_row/col/attr/nout`, VGA, COM1 | `console.lap` | shell; syscalls 1, 2, 3, 5, 14, 26, 27, 30, 32; PIT (retiro); excepciones de anillo 3 | cursor a medias; líneas mezcladas a mitad de palabra |
| `uline`, `uline_n` | `usermode.lap` | syscall 1; `uline_flush` en exit, fallo y retiro | por ranura |
| red: anillos y búfer de envío e1000, `net_*`, `udp_*` (sockets, colas), `tc_*` (TCP) | `net.lap`, `udp.lap`, `tcp.lap` | syscalls 12–22; IRQ e1000; PIT (`tcp_tick`, `udp_tick`); shell (`net/udp/tcp stat` lee, con `irq_save` para el chip; lo demás solo sin `bg_on`) | ya está todo con IF = 0: syscalls e IRQ, y el shell con `net_*_locked`/`irq_save` |
| teclado: `kbd_buf/head/tail` | `keyboard.lap` | IRQ1 produce, el shell consume | un productor y un consumidor |
| trazas: `tr_*` | `trace.lap` | IRQ, syscalls; shell (`trace`, solo sin `bg_on`) | `trace_hit` ya usa `irq_save` |

### Copihue (v0.45.29, `build/copihue/docs/REFERENCE.md`)

- `irq_save()`/`irq_restore(f)`, `cli()`/`sti()`, `hlt()`, `pause()`.
- Atómicos sobre `*volatile u32/u64`: `atomic_load_acquire/seq_cst`,
  `atomic_store_release/seq_cst`, `fetch_add`, `atomic_add`, `swap` (`xchg`),
  `compare_exchange` (`lock cmpxchg`), `fence`, `cpu_pause`. `let volatile`
  solo en escalares (no en arreglos).
- `interrupt fn` recibe el puntero al marco de la CPU; los 15 GPR quedan 120
  bytes debajo; reapuntar `frame` es el cambio de contexto del PIT.
- `syscall fn`: el cuerpo no toca `rbp` ni `r12`..`r15`; el epílogo pone en 0
  `rbx`, `rsi`, `rdi`, `r8`, `r9`, `r10` (y `rdx` salvo dos valores).
- `save_context`/`restore_context` (Ctx de 8 qwords: rip, rsp, rbp, rbx,
  r12..r15) sin nombrar registros.
- Una sola CPU: alcanza con IF = 0 para las secciones cortas; no hace falta
  pedir nada a Copihue.

### Línea base (`a718acf`, pin v0.45.29)

`make all` y `make qemu-test` completo: **307 `ok`**, 0 FAIL, salida 0, con
las pruebas UEFI corridas (`qemu-uefi-test`, `qemu-uefi-blk-test`, la parte
UEFI de `qemu_bigkernel_test`).

| | `a718acf` |
|---|---|
| `stage2.bin` (tope 4096) | 2521 B |
| `kernel.bin` | 744613 B |
| `.bss` | 997753 B |
| fin de imagen (tope `0x800000`) | `0x5a961e` |
