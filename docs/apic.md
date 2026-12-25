# Local APIC y timer del LAPIC (APIC-01)

`src/kernel/copihue/apic.lap`. Primer hito del APIC: el Local APIC (xAPIC)
del procesador de arranque queda detectado, mapeado, habilitado y con su timer
calibrado contra el PIT, corriendo en modo periódico a ~100 Hz en el vector
0x40. **El PIT (IRQ0, vector 32) y el 8259 siguen exactamente igual**: el
planificador, `ticks`, el teclado, el e1000 y el disco no cambian de fuente de
interrupción. El LAPIC solo cuenta sus propios ticks.

## Arranque

`kmain` llama a `apic_init()` después de los dos `timer: ticks=` (el PIT ya
corre e `idt_init` ya cargó la IDT) y antes de `zp_autoload`. Una línea por
COM1 y VGA:

```
apic: lapic active base=0xfee00000 id=0 init_cnt=624743
```

o, si no se puede usar, `apic: lapic unavailable (<causa>)` y el kernel sigue
con el PIT y el PIC, sin pánico.

Pasos (`apic_probe`):

1. **CPUID** hoja 0 (al menos la hoja 1) y hoja 1, EDX bit 9 (APIC en el
   chip). Sin él: `nocpu`.
2. **IA32_APIC_BASE** (MSR 0x1B, `rdmsr` de 64 bits en Copihue v0.45.47). Bit
   11 (APIC Global Enable) en 0: `disabled`. Bit 10 (x2APIC; los registros
   van por MSR y no hay MMIO) en 1: `x2apic`. La base física son los bits
   12..51 (`lapic_msr_base`); en QEMU, BIOS y UEFI, `0xfee00000` con el MSR en
   `0xfee00900` (bit 8 BSP y bit 11 habilitado).
3. **Mapeo MMIO**: la página de la base va en las tablas base (CR3 `0x1000`)
   en `LAPIC_VA = 0x3FFFF000` (última página del primer GiB, PD baja [511]:
   ahí no hay RAM ni otro MMIO, y `vm_free_slot` de `vm.lap` sigue
   encontrando la [256]) con `0x1B | NX`: presente, escritura, **PWT y PCD**
   (sin caché), **sin bit de usuario**. Como los BAR del e1000, AHCI y NVMe, el
   PML4 privado de un proceso de anillo 3 no tiene esa página: anillo 3 nunca
   la ve. Si `map_in` falla: `nomap` (y `apic` imprime el `MAP_E_*`).
4. **Versión** (offset 0x30): todo unos o cero no es un xAPIC: `badver`.
5. **Habilitado**: SVR (0xF0) = `0x100 | 0xFF` (APIC Software Enable, vector
   espurio 0xFF); TPR (0x80) = 0; LINT0 (0x350) = ExtINT (`0x700`) y LINT1
   (0x360) = NMI (`0x400`): el modo «virtual wire» por el que el 8259 sigue
   entregando sus IRQ a través del LAPIC.
6. **Calibración contra el PIT** (`lapic_calibrate`): divisor 16 (DCR 0x3E0 =
   0x3), LVT timer (0x320) enmascarado (`0x10000 | 0x40`), espera el borde de
   un tick del PIT, cuenta inicial (0x380) = `0xFFFFFFFF`, espera
   `LAPIC_CAL_TICKS` = 10 ticks del PIT (100 ms a 100 Hz) con `hlt`, lee la
   cuenta actual (0x390). `init_cnt = (0xFFFFFFFF - cur) / 10`: cuentas del
   LAPIC por tick del PIT (10 ms). Si la cuenta no bajó (cur 0 o init_cnt 0):
   `nocal`, y el timer queda enmascarado. En QEMU (TCG) salen ~6.2 millones de
   cuentas en 10 ticks, `init_cnt` ~620000.
7. **Timer periódico**: LVT timer = `0x20000 | 0x40` (periódico, vector 0x40,
   sin máscara), cuenta inicial = `init_cnt`.

`lapic_state` dice el resultado, una causa por valor (regla sshhole): 0
`unprobed`, 1 `active`, 2 `nocpu`, 3 `disabled`, 4 `x2apic`, 5 `nomap`, 6
`badver`, 7 `nocal`.

## IDT

`idt.lap` pasa de 48 a 256 entradas (`limit = 256 * 16 - 1 = 4095`). Las 0..47
son las de siempre (excepciones, PIT, teclado, maestro y esclavo del 8259).
Nuevas:

- **0x40 `irq_lapic_timer`**: suma `lapic_ticks`; si llegó en anillo 3 suma
  `lapic_user`. Conmuta a CR3 `0x1000` si el CR3 actual es otro (el PML4 de un
  proceso, que no tiene `LAPIC_VA`; suma `lapic_cr3sw`), escribe 0 en EOI
  (0xB0) y vuelve al CR3 que encontró. No planifica.
- **0xFF `irq_lapic_spurious`**: suma `lapic_spurious` y retorna **sin EOI**
  (una interrupción espuria no pone ningún bit en ISR).

Las otras entradas (48..63, 65..254) quedan en cero, no presentes. Las dos
nuevas son puertas de DPL 0: un `int 0x40` o `int 0xff` desde anillo 3 da
#GP, como antes cualquier vector de 48 en adelante (que pasaba del límite).

## Comando `apic`

```
lapageria> apic
apic state=active
apic base=0xfee00000 msr=0xfee00900
apic id=0 version=0x00000014 maxlvt=5
apic svr=0x000001ff lvt_timer=0x00020040 cur=473821
apic init_cnt=618187 cal_ticks=10 cal_elapsed=6181875
apic lapic_ticks=122 spurious=0 user=0 cr3sw=0 pit_ticks=332
```

- `base`: dirección física de los registros (de IA32_APIC_BASE); `msr`: el MSR
  entero (bits bajos).
- `id`: APIC ID (bits 24..31 de 0x20); `version`: bits 0..7 de 0x30 (0x14 en
  QEMU); `maxlvt`: bits 16..23 de 0x30, el índice de la última entrada LVT
  (5 en QEMU: seis entradas).
- `svr`: el SVR leído (bit 8 = habilitado, bits 0..7 = vector espurio);
  `lvt_timer`: el LVT del timer; `cur`: la cuenta actual del timer.
- `init_cnt`: cuentas por 10 ms; `cal_elapsed`: cuentas medidas en
  `cal_ticks` ticks del PIT.
- `lapic_ticks`, `spurious`, `user`, `cr3sw`: contadores vivos; `pit_ticks`:
  el `ticks` del PIT en el mismo momento.

Sin LAPIC solo sale `apic state=<causa>` (y `apic map=<MAP_E_*>` con
`nomap`). Los registros se leen con IF = 0 y CR3 `0x1000`. Se permite con
zonas en segundo plano (solo lee).

Errores (`apic fail <n> <slug>`):

| Código | Causa |
|---|---|
| 1 `args` | `apic` con cualquier palabra de más (`apic foo`); no imprime estado |

Espacios al final no son un argumento.

`irqs` agrega una línea `lapic_ticks <n>` después de `kbd_lost`.

## Prueba

`tests/qemu_apic01_test.sh` (`make qemu-apic01-test`, también en `make
qemu-test`). Arranca por BIOS (`-cpu qemu64`, imagen + disco de datos IDE) y
por UEFI (OVMF, q35, ESP de `make uefi-image`; sin firmware falla, salvo
`APIC01_NO_UEFI=1`, que lo dice con un `SKIP`). En cada uno, 9 `ok`:

1. línea de arranque `apic: lapic active base=0x... id=N init_cnt=N`;
2. base = `msr & ~0xfff` = `0xfee00000`, MSR con bit 11 y sin x2APIC;
3. APIC ID igual al del arranque, versión 0x10..0x15, maxlvt >= 3;
4. SVR con bit 8 y espurio 0xff, LVT timer `0x00020040`;
5. `init_cnt > 0` y `= cal_elapsed / cal_ticks`;
6. `spin 50` entre dos `apic`: `lapic_ticks` sube entre la mitad y el doble de
   lo que sube el PIT (interrupciones reales a ~100 Hz), spurious 0;
7. `apic foo` da `apic fail 1 args` sin estado; `apic   ` no es argumento;
8. `irqs` con `kbd_lost 0` y `lapic_ticks`; el PIT y el teclado siguen;
9. `sched` (dos procesos de anillo 3 con PML4 propio): `user > 0`,
   `cr3sw > 0` y `sched ok`.

Contra la base `981dad0` falla (salida 1) en el primer paso: no hay línea
`apic:` al arrancar. Logs: `docs/apic01-vs-base-981dad0.log` y
`docs/apic01-vs-apic-01.log`.

## Lo que falta (hitos siguientes)

- Pasar el planificador del PIT al timer del LAPIC y apagar el PIT.
- ~~I/O APIC para enrutar teclado, e1000 y disco sin el 8259.~~ Hecho en
  IOAPIC-01 ([ioapic.md](ioapic.md)): el PIT, el teclado, COM1 y el e1000
  entran por el I/O APIC, LINT0 queda enmascarado y los manejadores mandan
  EOI al LAPIC.
- x2APIC (registros por MSR) y los AP (SMP: INIT-SIPI-SIPI).
