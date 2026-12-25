# I/O APIC (IOAPIC-01)

`src/kernel/copihue/ioapic.lap`. El I/O APIC que describe la MADT (ACPI-01,
[acpi.md](acpi.md)) toma las IRQ externas, las entrega al Local APIC del BSP
(APIC-01, [apic.md](apic.md)) y el 8259 queda **enmascarado entero**
(`0xFF` en `0x21` y `0xA1`). Si no hay un I/O APIC válido, el kernel sigue en
**modo pic** (8259 + LAPIC en «virtual wire») exactamente como antes.

## Arranque

`kmain` llama a `ioapic_init()` después de `apic_init()` y `acpi_init()`. Una
línea por COM1 y VGA:

```
ioapic: active base=0xfec00000 id=0 ver=0x20 max_redir=23 mode=ioapic
```

o `ioapic: unavailable (<causa>) mode=pic`.

`ioapic_init` corre con IF = 0 y CR3 `0x1000`, en dos fases:

1. **`ioapic_probe`, sin escribir ninguna entrada de redirección.**
   - `acpi_state` tiene que ser `ok` (`noacpi`) y el LAPIC estar activo
     (`nolapic`: sin él no hay destino ni EOI).
   - La MADT tiene que traer un I/O APIC (`noioapic`) y uno con
     `gsi_base = 0`, el de las ISA IRQ (`badgsi`).
   - La dirección: distinta de 0, por debajo de 4 GiB, alineada a 16, con
     IOREGSEL..IOWIN dentro de la página y fuera de la página del LAPIC
     (`badaddr`).
   - Las ISO se copian (`acpitest` re-parsea `acpi_iso_*`) y se validan: todas
     guardadas por `acpi.lap` (no más de 16), bus 0, IRQ <= 15, polaridad y
     disparo no reservados (`10`), y una sola ISO por IRQ (`badiso`).
   - Mapeo: la página va en `IOAPIC_VA = 0x3FFFE000` (la de al lado del
     LAPIC, PD baja [511]) con `0x1B | NX`: presente, escritura, **PWT y PCD**
     (MMIO sin caché), sin bit de usuario (`nomap`, con el `MAP_E_*`).
   - `IOAPICID` (registro `0x00`, bits 24..27) e `IOAPICVER` (`0x01`: versión
     en 0..7, `max_redir` en 16..23). Todo unos o `max_redir < 15` es
     `badver` (y se desmapea).
   - Rutas de las IRQ del kernel (ver abajo). Un GSI fuera de
     `gsi_base..gsi_base + max_redir` es `badgsi`; dos IRQ en el mismo GSI, o
     una IRQ sin ISO cuyo GSI identidad es destino de la ISO de otra, es
     `conflict` (`ioapic` imprime `bad irq=N gsi=N`).
2. **`ioapic_activate`, solo si el probe dio `active`.**
   - Enmascara las entradas `0..max_redir` (bit 16).
   - Programa cada ruta enmascarada: palabra alta (destino = LAPIC ID del BSP,
     bits 56..63) y después la baja (vector, entrega fija, destino físico,
     polaridad bit 13, disparo bit 15, máscara bit 16).
   - El PIT pasa al modo 2 (generador de tasa, mismo divisor, 100 Hz). Con el
     modo 3 (onda cuadrada) de `pit_init` el GSI 2 del I/O APIC de QEMU
     entregaba el doble: 200 ticks por segundo, medidos contra el reloj y
     contra el timer del LAPIC, y el plazo de 5 s de httpd vencía a los 2 s
     (`qemu_http_test.sh`). En modo pic el PIT sigue en modo 3.
   - 8259 con máscara `0xFF`/`0xFF` (su INTR baja), EOI a los dos por si
     quedaba algo en servicio y recién después LINT0 del LAPIC (ExtINT)
     enmascarado (`0x10700`); `pic_masked` se lee de vuelta de los puertos.
     En ese orden: con LINT0 cerrado primero, una IRQ0 pendiente en el 8259
     deja INTR arriba y QEMU (TCG) entrega una interrupción sin vector al
     volver IF a 1 (`#GP err=0xfffffffa`, visto una vez en
     `qemu_burst_test.sh`).
   - `ioapic_on = 1`, `kbd_flush()` (un byte pendiente dejaría la línea
     arriba y un I/O APIC por flanco no vería nunca la siguiente) y se
     desenmascaran las rutas.

Una falla en la fase 1 no toca el I/O APIC, el LAPIC ni el 8259: el PIT, el
teclado y el e1000 siguen por el 8259 sin perder interrupciones. Cada causa es
un valor distinto de `ioapic_state` (regla sshhole).

| `ioapic_state` | Causa |
|---|---|
| 0 `unprobed` | Todavía no se probó |
| 1 `active` | Modo ioapic |
| 2 `noacpi` | `acpi_state` no es `ok` (sin MADT) |
| 3 `nolapic` | El LAPIC no está activo |
| 4 `noioapic` | La MADT no trae I/O APIC |
| 5 `badaddr` | Dirección del I/O APIC inválida |
| 6 `nomap` | `map_in` falló |
| 7 `badver` | `IOAPICVER` todo unos o `max_redir < 15` |
| 8 `badgsi` | Ningún I/O APIC con GSI base 0, o un GSI fuera de su ventana |
| 9 `badiso` | ISO mal formada, repetida o truncada |
| 10 `conflict` | Dos IRQ en el mismo GSI |

## Rutas e ISO

IRQ que usa el kernel, en el vector `0x20 + IRQ` (los mismos de antes: la IDT
no cambia de vectores):

| IRQ | Dispositivo | Vector | En QEMU |
|---|---|---|---|
| 0 | PIT (planificador, `ticks`) | `0x20` | ISO -> GSI 2, high/edge |
| 1 | Teclado PS/2 | `0x21` | GSI 1, high/edge (ISA por defecto) |
| 4 | COM1 | `0x24` | GSI 4, high/edge; la UART va por sondeo (IER = 0), así que no llega nunca; `irq_com1` vacía IIR/LSR/MSR y manda EOI si llegara |
| línea PCI (`net up`) | e1000 | `0x20 + línea` | BIOS: IRQ 11 con ISO -> GSI 11, high/level |

El disco no usa IRQ (ATA con nIEN; AHCI y NVMe por sondeo). El timer del
LAPIC sigue en `0x40`, aparte.

Resolución (`ioapic_resolve`): sin ISO, GSI = IRQ y, para ISA, active-high y
edge. Con ISO, GSI de la ISO y sus flags MPS INTI: polaridad (bits 0..1: `01`
high, `11` low, `00` conforme al bus = high) y disparo (bits 2..3: `01` edge,
`11` level, `00` conforme = edge). Una línea PCI sin ISO va por nivel y
active-low.

El e1000 se arma tarde: `net_irq_setup` llama a `irq_line_on(línea, vector)`,
que en modo ioapic resuelve, programa y desenmascara la ruta (si no se puede,
`net` queda en sondeo) y en modo pic abre la máscara del 8259 como antes.
`net_irq_off` llama a `irq_line_off`, que la enmascara y la saca de la tabla.

## EOI

`irq_timer`, `irq_kbd`, `irq_net`, `irq_com1` y los talones `irq_master` /
`irq_slave` terminan en `irq_eoi(línea)`:

- **modo ioapic**: EOI del LAPIC (0 en `0xB0`) con CR3 `0x1000` y vuelta,
  como `irq_lapic_timer` (el PML4 privado de un proceso no tiene
  `LAPIC_VA`). El LAPIC lo difunde al I/O APIC y baja Remote IRR en las
  rutas por nivel (el e1000 lee ICR antes, así que la línea ya bajó). Cuenta
  `ioapic_cnt[línea]` e `ioapic_irqs`; un talón suma `ioapic_stray`.
- **modo pic**: EOI al maestro (y al esclavo si la línea es >= 8), como antes.

## Comando `ioapic`

Permitido con zonas en segundo plano. Lee los registros con IF = 0:

```
ioapic active base=0xfec00000 id=0 ver=0x20 gsi_base=0 max_redir=23 pic_masked=1 mode=ioapic
ioapic madt_id=0 entries=24 isos=5 dest=0 lint0=masked pic=0xff/0xff
ioapic route irq=0 gsi=2 vec=0x20 pol=high trig=edge dest=0 masked=0 src=iso count=1534
ioapic route irq=1 gsi=1 vec=0x21 pol=high trig=edge dest=0 masked=0 src=default count=58
ioapic route irq=4 gsi=4 vec=0x24 pol=high trig=edge dest=0 masked=0 src=default count=0
ioapic irqs=1592 stray=0 lapic_ticks=1530 pit_ticks=1734
```

Las columnas de cada ruta (vector, polaridad, disparo, destino, máscara) salen
de la entrada de redirección leída del hardware, no de la tabla del kernel.
`pit_ticks` cuenta desde el arranque; `count` de `irq=0` solo desde que el
I/O APIC está activo. En modo pic:

```
ioapic unavailable state=noacpi mode=pic pic_masked=0
```

más una línea de detalle para `nomap`, `badgsi`, `conflict`, `badiso` y
`badaddr`. Con argumentos: `ioapic fail 1 args`, sin estado. `irqs` agrega
`ioapic_irqs N` (0 en modo pic).

## Prueba

`tests/qemu_ioapic01_test.sh` (`make qemu-ioapic01-test`, también en
`make qemu-test`). Tres arranques:

- **BIOS** (pc, e1000) y **UEFI** (OVMF, q35; sin firmware falla salvo
  `IOAPIC01_NO_UEFI=1`, que lo dice con `SKIP`): la línea de arranque;
  `ioapic` con `base=0xfec00000`, `gsi_base=0`, `max_redir=23`,
  `entries=24`, `pic_masked=1`, `lint0=masked`, `pic=0xff/0xff`; las rutas
  de IRQ 0, 1 y 4 comparadas con las ISO que imprime `acpi` (IRQ0 -> GSI 2) y
  con el LAPIC ID de `apic`; teclado (`sendkey`) y reloj con el 8259
  enmascarado (suben `kbd_irqs`, `ioapic_irqs`, la cuenta de `irq=1`, y la de
  `irq=0` igual a lo que suben los `ticks`, +-2; `stray=0`); el PIT a ~100 Hz
  (contra el timer del LAPIC, 3/4..4/3, y contra el reloj del anfitrión, 60..140
  ticks por segundo); `ioapic foo` da
  `ioapic fail 1 args`; `sched` (anillo 3, PML4 propio) sigue andando con el
  EOI del LAPIC. Solo BIOS: `net` da `net irq ok` por el I/O APIC y, con
  `net up`, la ruta de IRQ 11 aparece por nivel y cuenta IRQ; `net down` la
  quita.
- **BIOS sin ACPI** (`-machine pc,acpi=off`): `ioapic: unavailable (noacpi)
  mode=pic`, `ioapic unavailable state=noacpi mode=pic pic_masked=0`, y el
  PIT, el teclado y `net irq ok` siguen por el 8259 con `ioapic_irqs 0`.

Contra la base `d659d66` falla (salida 1) en el primer paso: no hay línea
`ioapic:` al arrancar (`docs/ioapic01-vs-base-d659d66.log`).

## Lo que falta

- Más de un I/O APIC (GSI >= 24) y las líneas PCI por `_PRT` (AML); hoy la
  línea PCI es la de `0x3C`, que en QEMU coincide con el GSI.
- NMI por la MADT (subentradas tipo 4) y LINT1 según ella.
- Repartir IRQ entre CPUs cuando arranquen los AP (SMP).
