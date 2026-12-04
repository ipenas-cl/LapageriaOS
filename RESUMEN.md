# SCHED: planificador apropiativo (el shell y las zonas en segundo plano avanzan a la vez)

Rama `sched-apropiativo`, desde `171a717` (main, PR 79: pin de Copihue
v0.45.28). Copihue v0.45.28 sin cambios (`build/copihue`).

## Paso 0: inventario (cómo está en `171a717`)

- **Zonas en segundo plano** (`sched.lap`, bloque `bg_*`; `docs/zonas.md`
  «Zonas en segundo plano»). `zone boot <z> bg` arma el proceso y vuelve al
  prompt. Los procesos solo avanzan mientras el shell espera una tecla:
  `kbd_getc` → `bg_step` → `bg_run` (guarda el shell con `save_context` en
  `shell_ctx` y reanuda el marco del proceso con `resume_frame`). Vuelve al
  shell una tecla (`bg_preempt`, desde el PIT, si el proceso está en anillo 3
  o en la tarea ociosa), un recv/accept sin otro listo (`udp_park`/`tcp_park`
  con `q = -1` → `bg_shell` → `restore_context(shell_ctx)`) o el último exit.
  Con `bg_on` y `sched_on == 0` (el shell corre un comando) `irq_timer` solo
  llama a `udp_tick`: nadie planifica y los procesos quedan quietos.
- **PIT** (`idt.lap`, `irq_timer`): con `sched_on`, `zcpu_tick`, `udp_tick`,
  `timer_should_switch` (cuota por ventana, tope `cputot` con `zm_cpu_reap`,
  tarea ociosa `timer_idle_switch`, y si no, el otro proceso cada tick) y
  `bg_preempt`. El cambio es `frame = saved_ksp + 120`: el epílogo relee
  `frame`, pone `rsp = frame - 120`, saca los 15 GPR e `iretq`.
- **Contexto**: `Ctx` (`gdt.lap`) son 8 qwords (rip, rsp, rbp, rbx, r12-r15);
  `shell_ctx` y `resume_shell` sirven a `sched_go`, `bg_run`, `enter_user` y
  las demos. El marco de un proceso son 20 qwords (15 GPR + rip, cs, rflags,
  rsp, ss) en su pila de TSS.rsp0 (`proc_ksp`); `forge` arma uno con los GPR
  en 0. Syscalls con IF = 0 (SFMASK 0x200, `program_syscall`).
- **Ranuras** (`fork.lap`): 2. `proc_stacks`: TSS.rsp0 en 0x60000/0x68000 y
  pila de syscall en 0x70000/0x78000, cada una con su guarda debajo
  (`kguard_va`, `nx.lap`: 0x58000..0x86000, 7 guardas en la identidad baja, más
  la del shell en la vista alta); la RAM baja 0x58000..0x90000 está llena.
  Tablas `[i64; 2]` en `sched.lap` (proc_*), `fork.lap` (ppid, xcode),
  `udp.lap` (udp_wait/wsock/wdl), `tcp.lap` (tcp_cpend/cfd y tcp_fdmap[16]
  = 4 por ranura... con índice `me * 4`), `usermode.lap` (uline[256] = 2 ×
  128, uline_n); `proc_pages[64]` (32 por ranura), `proc_img[32]` (16 por
  ranura); bucles `< 2` en `zone.lap`, `zman.lap`, `udp.lap`, `tcp.lap`;
  `sys_fork` toma `1 - pp`. `exec.lap` `ex_*[2]` no son ranuras de proceso:
  son las dos imágenes que `exec2` deja preparadas.
- **Estados**: 0 libre, 1 listo, 2 corriendo, 3 saliendo, 4 dormido en
  recv/accept, 5 zombi, 6 en wait. `wait_park` duerme al padre (6) con un
  marco que vuelve a ejecutar el `syscall`; `exit_current` despierta al padre
  en 6. `sys_wait`: si el hijo vive y no hay `other_runnable(me)`, devuelve
  `WAIT_E_ALIVE` (-61) en vez de dormir.
- **Códigos**: `FORK_E_NOSLOT` -41 («la otra ranura está ocupada»),
  `FORK_E_NPROC` -43 (tope de procesos de la zona). `zone fail 54
  sin-proceso-libre` sale en tres casos distintos: sin ranura libre
  (`zm_boot_bg`, y -54 en la syscall 32 `zm_sys_boot`), `zone boot` sin bg con
  alguna ranura ocupada (`zm_boot_cmd`) y el tope de procesos de la zona
  (`zm_build_err`, `zone_errno == 4`). Las zonas con manifiesto tienen
  `zone_maxproc = 2` fijo; la global 8.
- **cputot** (`zman.lap`): `zm_cpu_charge` desde `zcpu_tick` marca la zona
  `cpu-stopped`; `zm_cpu_reap` (solo con `sched_on`) retira sus procesos, al
  que corre solo si está en anillo 3.
- **Teclado** (`keyboard.lap`): `kbd_getc` hace `bg_step` con `bg_on`, si no
  `hlt`.
- **Pruebas que cuentan 2 ranuras**: `qemu_fork_test.sh` («fork again
  err=-41» con el hijo vivo), `qemu_zoneip_test.sh` (e) («con las dos ranuras
  ocupadas zone boot da 54», con y sin bg), `qemu_shell_test.sh` (`vm
  kguard`: `cr2=0x60000 guards=8`).

## Línea base (`171a717`)

`make all`: `kernel.bin` 715405 B, `.bss` 468648 B, fin de imagen `0x521135`
(tope `0x800000`), `stage2.bin` 2521 B (tope 4096). `make qemu-test`
completo: **300 `ok`**, sin FAIL, con las pruebas UEFI corridas (OVMF).
