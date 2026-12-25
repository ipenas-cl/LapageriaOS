# LapageriaOS — kernel y arranque en Copihue.
#
# Targets:
#   all        Construye build/lapageriaos.img (etapa 1 + etapa 2 + kernel plano).
#   qemu       Arranca esa imagen en QEMU con consola curses (teclado PS/2).
#   qemu-test  Arranque sin pantalla: sendkey y comprobaciones por COM1.
#   qemu-udp-test  Solo la prueba de red por IRQ y UDP (tests/qemu_udp_test.sh).
#   qemu-big-test  Solo programas de varias páginas, AXE2 (tests/qemu_big_test.sh).
#   mkaxe-test  Solo scripts/mkaxe.sh en el anfitrión (tests/mkaxe_test.sh).
#   qemu-axe2-test  Solo AXE2 del compilador y ataques de anillo 3 (tests/qemu_axe2_test.sh).
#   qemu-atk1-test  Solo ataques de anillo 3 contra un AXE1 (tests/qemu_atk1_test.sh).
#   qemu-fast-test  Solo la retransmisión rápida de TCP con pérdida real (tests/qemu_fast_test.sh).
#   qemu-burst-test  Solo la pérdida de varios segmentos en una ráfaga de TCP (tests/qemu_burst_test.sh).
#   qemu-shell-test  Solo el arranque, las demos (nx, hh, user, sched con guarda) y el resto del shell (tests/qemu_shell_test.sh).
#   qemu-vm-test  Solo la lectura de NULL en anillo 0 sin sonda: diagnóstico y alto (tests/qemu_vm_test.sh).
#   qemu-stab-test  6 corridas de las dos baterías de ataques, de la retransmisión rápida y de la pérdida en ráfaga,
#              con -icount shift=7 y sin icount.
#   qemu-tcp-test  Solo la prueba de TCP (tests/qemu_tcp_test.sh).
#   qemu-http-test  Solo el servidor HTTP/1.0 de anillo 3 (tests/qemu_http_test.sh).
#   qemu-http02-test  Solo /www, /zonas y /fs de httpd (tests/qemu_http02_test.sh, HTTP-02).
#   qemu-http03-test  Solo httpd concurrente con accept() + fork() (tests/qemu_http03_test.sh, HTTP-03).
#   qemu-trace-test  Solo la prueba de trazas (tests/qemu_trace_test.sh).
#   qemu-dtrace-test  Solo el trazador con filtros, maestro y negación por zona (tests/qemu_dtrace_test.sh).
#   qemu-cow-test  Solo la copia en escritura de fork: refcount, cuota de zona y sin fugas (tests/qemu_cow_test.sh).
#   qemu-dtrace2-test  Solo las agregaciones en vivo (trace agg) y la ráfaga de teclado (tests/qemu_dtrace2_test.sh).
#   qemu-zswitch-test  Solo el cambio de zona en switch_to (tests/qemu_zswitch_test.sh).
#   qemu-iso-test  Solo el aislamiento entre zonas (tests/qemu_iso_test.sh).
#   qemu-zoneip-test  Solo la IP por zona y las zonas en segundo plano (tests/qemu_zoneip_test.sh).
#   qemu-zpersist-test  Solo los manifiestos guardados en /etc/zonas entre reinicios (tests/qemu_zpersist_test.sh).
#   qemu-zquota-test  Solo la cuota de disco por zona (zone dquota), con reinicio (tests/qemu_zquota_test.sh).
#   qemu-zonanet01-test  Solo la IP exclusiva por zona (zone ip) y el aislamiento de red, con reinicio (tests/qemu_zonanet01_test.sh).
#   qemu-smf01-test  Solo la supervisión y el reinicio automático de zonas (SMF-01), con reinicio (tests/qemu_smf01_test.sh).
#   qemu-zonasvc01-test  Solo los manifiestos multiprograma por zona (zone svc, service=), con reinicio (tests/qemu_zonasvc01_test.sh, ZONA-SVC-01).
#   qemu-apic01-test  Solo el Local APIC, el timer del LAPIC calibrado y `apic`, BIOS y UEFI (tests/qemu_apic01_test.sh, APIC-01).
#   qemu-memsec01-test  Solo NXE, WP, W^X estricto, guardas, #PF clasificado y `memsec`, BIOS y UEFI (tests/qemu_memsec01_test.sh, MEM-SEC-01).
#   qemu-acpi01-test  Solo el parser ACPI (RSDP, RSDT/XSDT, MADT) y `acpi`/`acpitest`, BIOS -smp 1/2 y UEFI -smp 2 (tests/qemu_acpi01_test.sh, ACPI-01).
#   qemu-sched-test  Solo el planificador apropiativo, las N ranuras y wait bloqueante (tests/qemu_sched_test.sh).
#   qemu-shellpreempt-test  Solo el shell apropiable en comandos y los candados (tests/qemu_shellpreempt_test.sh).
#   qemu-red04-test  Solo el candado LK_NET y los comandos de red con zonas en segundo plano (tests/qemu_red04_test.sh).
#   qemu-red05-test  Solo los sockets heredados en fork con conteo de referencias (tests/qemu_red05_test.sh).
#   qemu-fs2-test  Solo directorios, archivos grandes, scrub y raíz por zona
#              (tests/qemu_fs2_test.sh).
#   qemu-fs3-test  Solo fs migrate, fs snap rm y fs rm -r (tests/qemu_fs3_test.sh;
#              necesita cc para scripts/mkv1.c).
#   qemu-fs03-test  Solo fs diff, fs snap del y fs stat sin ruta (tests/qemu_fs03_test.sh).
#   qemu-fs04-test  Solo fs cp, fs mv atómico y fs rm -r con snapshots (tests/qemu_fs04_test.sh).
#   qemu-fs05-test  Solo fs send y fs recv de snapshots con CRC32, con reinicio (tests/qemu_fs05_test.sh).
#   qemu-fs06-test  Solo fs send -i y fs recv incremental (COW sobre la base, huella), con reinicio (tests/qemu_fs06_test.sh).
#   qemu-obs02-test  Solo el historial del shell (history, flechas) y top (tests/qemu_obs02_test.sh, OBS-02).
#   qemu-ata-test  Solo la prueba del timeout ATA con -icount shift=4 (tests/qemu_ata_test.sh).
#   qemu-ahci-test  Solo la lectura de sectores por AHCI (tests/qemu_ahci_test.sh).
#   qemu-ahci-fs-test  disk y fs sobre el disco SATA, por blk (tests/qemu_ahci_fs_test.sh, HR-03).
#   uefi-image  Arma la ESP build/uefi/esp: EFI/BOOT/BOOTX64.EFI (cargador UEFI en Copihue, HR-02) y kernel.bin.
#   uefi-pe-test  Solo la comprobación estática del PE32+ (sin QEMU).
#   qemu-uefi  Arranca el kernel por UEFI en QEMU con OVMF (OVMF_CODE/OVMF_VARS/OVMF_BIOS; falla si no hay).
#   qemu-uefi-test  Solo el arranque UEFI del kernel automatizado (tests/qemu_uefi_test.sh).
#   qemu-uefi-blk-test  Bajo UEFI (q35, sin IDE) disk y fs por AHCI (tests/qemu_uefi_blk_test.sh, HR-03).
#   qemu-cpu-test  Solo la cuota de CPU por zona (tests/qemu_cpu_test.sh), normal y con -icount shift=4.
#   debug      Igual que qemu, y espera a gdb en tcp::1234 (-s -S).
#   clean      Borra build/.
#   help       Muestra esta lista.
#
# La primera vez `all` clona y compila Copihue en build/copihue.
# COPIHUE_COMMIT fija la etiqueta. COPIHUE=/ruta/copihue usa un binario local
# y no clona el repositorio.
#
# Disco (imagen cruda de DISK_SECTORS sectores de 512 bytes):
#   LBA 0                         etapa 1 (boot.lap, copihue --boot, 512 bytes)
#   LBA 1 .. STAGE2_SECTORS       etapa 2 en STAGE2_ORG
#   LBA KERNEL_LBA ..             kernel (hasta KERNEL_MAX_SECTORS sectores),
#                                 copiado a físico KERNEL_PHYS (0x400000),
#                                 enlazado en 0xFFFFFFFF80400000
#   (DISK_SECTORS = KERNEL_LBA + KERNEL_SECTOR_CAP: no queda cola libre)
# KERNEL_LBA es 1 + STAGE2_SECTORS. boot.lap tiene que contener los mismos
# STAGE2_SECTORS y STAGE2_ORG, y el salto a STAGE2_ORG. stage2.lap contiene
# `dq KERNEL_LBA` y el marcador `dw 0; // KERNEL_SECTORS`. La regla de la
# etapa 2 reescribe ese marcador, en una copia bajo build/, con
# ceil(kernel.bin / 512).
#
# Un paquete INT 13h, con offset 0, admite 128 sectores (64 KiB): el
# offset es de 16 bits. stage2.lap lee de a 128 sectores a un rebote en
# 0x10000 (segmento 0x1000) y copia cada trozo con INT 15h AH=87h a
# KERNEL_PHYS + 64 KiB * k. El conteo total sigue siendo el marcador
# KERNEL_SECTORS, escrito por make.
#
# SG-02: el tope ya no es la memoria convencional (antes 0x58000, por las
# pilas fijas de 0x60000..0x90000). BOOT-02: la imagen vive en
# KERNEL_IMAGE_MIB MiB de la ventana alta (PD alta [2], [3], ...; físico
# 0x400000..KERNEL_IMAGE_END, VA 0xFFFFFFFF80400000..): archivo + .bss
# tienen que caber ahí. La .bss no ocupa sectores (nasm -f bin no la
# escribe; _start la pone a cero). Tope del archivo: KERNEL_MAX_SECTORS =
# KERNEL_SECTOR_CAP (la región entera). make calcula el fin real de la imagen
# (__bss_end) con scripts/kimage_end.sh: la .bss empieza alineada a 4096
# después de kernel.bin y lleva sus `align` internos (SMF-01: sumar solo los
# res* la dejaba hasta ~8 KiB corta), y falla si ese fin pasa de
# KERNEL_IMAGE_END. La
# etapa 2 y el cargador UEFI vuelven a validar el tamaño al arrancar. Ver
# docs/higher-half.md.

PROJECT_NAME = LapageriaOS
VERSION = 0.8
ARCH = x86_64

SRC_DIR = src
BUILD_DIR = build
TESTS_DIR = tests

KERNEL_SRC = $(SRC_DIR)/kernel
BOOT_SRC = $(SRC_DIR)/bootloader

BOOTLOADER = $(BUILD_DIR)/boot.bin
STAGE2 = $(BUILD_DIR)/stage2.bin
KERNEL = $(BUILD_DIR)/kernel.bin
OS_IMAGE = $(BUILD_DIR)/lapageriaos.img

STAGE2_ORG = 0x8200
STAGE2_SECTORS = 8
KERNEL_LBA = 9
# BOOT-02: la región de la imagen (archivo + .bss) mide KERNEL_IMAGE_MIB MiB
# desde 0x400000, en páginas de 2 MiB de la PD alta ([2], [3], ...). De este
# número salen todos los demás: el fin de imagen, el tope de sectores, el
# tamaño del disco de arranque, el `dw ...; // KERNEL_SECTOR_CAP` de
# stage2.lap y el `const KERNEL_IMAGE_MIB` de loader.lap y de paging.lap (las
# reglas de abajo comprueban que coincidan). Par (páginas de 2 MiB), al menos
# 4, y a lo más 14: stage2 compara los sectores con `>` con signo en u16
# (tope 32767) y copia con INT 15h, base de 24 bits. 4 deja la imagen en
# 0x400000..0x7FFFFF; OVMF usa 0x800000.. al arrancar (ver docs/higher-half.md).
KERNEL_IMAGE_MIB = 4
ifeq ($(filter 4 6 8 10 12 14,$(KERNEL_IMAGE_MIB)),)
$(error KERNEL_IMAGE_MIB=$(KERNEL_IMAGE_MIB): tiene que ser par, entre 4 y 14)
endif
KERNEL_LOAD_ADDR := $(shell echo $$((0x400000)))
KERNEL_IMAGE_BYTES := $(shell echo $$(( $(KERNEL_IMAGE_MIB) * 1048576 )))
KERNEL_IMAGE_END := $(shell echo $$(( $(KERNEL_LOAD_ADDR) + $(KERNEL_IMAGE_BYTES) )))
KERNEL_LINK = 0xFFFFFFFF80400000
KERNEL_SECTOR_CAP := $(shell echo $$(( $(KERNEL_IMAGE_MIB) * 2048 )))
# Disco de arranque: etapa 1, etapa 2 y la región entera del kernel. Antes era
# un disquete de 2880 sectores, que ya no alcanza.
DISK_SECTORS := $(shell echo $$(( $(KERNEL_LBA) + $(KERNEL_SECTOR_CAP) )))
KERNEL_MAX_SECTORS := $(shell a=$$(($(DISK_SECTORS)-$(KERNEL_LBA))); b=$(KERNEL_SECTOR_CAP); if [ $$a -lt $$b ]; then echo $$a; else echo $$b; fi)
KERNEL_MAX_BYTES := $(shell echo $$(( $(KERNEL_MAX_SECTORS) * 512 )))
export KERNEL_IMAGE_MIB KERNEL_IMAGE_END

# BOOT-02: KERNEL_PAD_KIB=N agrega N KiB de relleno (0xA5) al final de .data,
# antes de la .bss, para probar un kernel grande (tests/qemu_bigkernel_test.sh,
# siempre con BUILD_DIR aparte). Sin la variable el kernel es el de siempre: la
# raíz es kernel.lap. Con ella, la raíz es una copia en $(BUILD_DIR) con los
# import a src/ y un import más, pad.lap.
KERNEL_PAD_KIB ?=
ifneq ($(KERNEL_PAD_KIB),)
KERNEL_ROOT = $(BUILD_DIR)/kernel_pad.lap
else
KERNEL_ROOT = $(KERNEL_SRC)/copihue/kernel.lap
endif

# Disco de datos, aparte de la imagen de arranque. 2048 sectores de
# 512 bytes (1 MiB). QEMU lo cuelga como esclavo del IDE primario
# (index=1, ide0-hd1). El primer -drive sigue siendo lapageriaos.img
# en el maestro (ide0-hd0). Ver docs/disco.md.
DATA_IMG = $(BUILD_DIR)/data.img
DATA_SECTORS = 2048
QEMU_DRIVES = -drive format=raw,file=$(OS_IMAGE) -drive file=$(DATA_IMG),format=raw,if=ide,index=1

# qemu64 expone NX: CPUID hoja 0x80000001, EDX bit 20. Sin ese bit el
# kernel no prende EFER.NXE (MSR 0xC0000080 bit 11). El mismo -cpu está
# en tests/qemu_shell_test.sh, .github/workflows/ci.yml y
# scripts/pre-commit.sh. No usar un modelo sin nx (qemu64,-nx).
QEMU_CPU = -cpu qemu64

# $(COPIHUE) se expande al leer las listas de prerequisitos. Tiene que
# existir antes de esas reglas: si no, la etapa 1 y la etapa 2 no esperan
# al compilador (el CI de la etapa 2 falló así la primera vez).
COPIHUE_REPO   ?= https://github.com/ipenas-cl/copihue.git
COPIHUE_COMMIT ?= v0.45.47
COPIHUE_DIR     = $(BUILD_DIR)/copihue
COPIHUE       ?= $(COPIHUE_DIR)/copihue

# kernel.lap importa estos archivos, en este orden, y es el que se compila.
# `copihue --flat` coloca fn _start al inicio del binario.
USER_IMGS = $(KERNEL_SRC)/copihue/user_imgs.lap

COPIHUE_KERNEL_SRC = $(KERNEL_SRC)/copihue/console.lap \
                     $(KERNEL_SRC)/copihue/keyboard.lap \
                     $(KERNEL_SRC)/copihue/pmm.lap \
                     $(KERNEL_SRC)/copihue/paging.lap \
                     $(KERNEL_SRC)/copihue/gdt.lap \
                     $(KERNEL_SRC)/copihue/sched.lap \
                     $(KERNEL_SRC)/copihue/usermode.lap \
                     $(KERNEL_SRC)/copihue/lock.lap \
                     $(KERNEL_SRC)/copihue/nx.lap \
                     $(KERNEL_SRC)/copihue/hh.lap \
                     $(KERNEL_SRC)/copihue/vm.lap \
                     $(KERNEL_SRC)/copihue/memsec.lap \
                     $(KERNEL_SRC)/copihue/idt.lap \
                     $(KERNEL_SRC)/copihue/apic.lap \
                     $(KERNEL_SRC)/copihue/acpi.lap \
                     $(KERNEL_SRC)/copihue/ata.lap \
                     $(KERNEL_SRC)/copihue/blk.lap \
                     $(KERNEL_SRC)/copihue/fs.lap \
                     $(KERNEL_SRC)/copihue/fs_send.lap \
                     $(KERNEL_SRC)/copihue/fs_incr.lap \
                     $(USER_IMGS) \
                     $(KERNEL_SRC)/copihue/exec.lap \
                     $(KERNEL_SRC)/copihue/fork.lap \
                     $(KERNEL_SRC)/copihue/zone.lap \
                     $(KERNEL_SRC)/copihue/zman.lap \
                     $(KERNEL_SRC)/copihue/zpersist.lap \
                     $(KERNEL_SRC)/copihue/net.lap \
                     $(KERNEL_SRC)/copihue/udp.lap \
                     $(KERNEL_SRC)/copihue/tcp.lap \
                     $(KERNEL_SRC)/copihue/trace.lap \
                     $(KERNEL_SRC)/copihue/ahci.lap \
                     $(KERNEL_SRC)/copihue/nvme.lap \
                     $(KERNEL_SRC)/copihue/shell.lap \
                     $(KERNEL_SRC)/copihue/kernel.lap

.PHONY: all ovmf-info qemu qemu-test qemu-apic01-test qemu-acpi01-test qemu-shell-test qemu-vm-test mkaxe-test qemu-axe2-test qemu-atk1-test qemu-fast-test qemu-burst-test qemu-stab-test qemu-big-test qemu-udp-test qemu-tcp-test qemu-http-test qemu-http02-test qemu-http03-test qemu-trace-test qemu-dtrace-test qemu-dtrace2-test qemu-zswitch-test qemu-iso-test qemu-fs2-test qemu-fs3-test qemu-fs03-test qemu-fs04-test qemu-fs05-test qemu-fs06-test qemu-ata-test qemu-ahci-test qemu-ahci-fs-test uefi-image uefi-pe-test qemu-uefi qemu-uefi-check qemu-uefi-test qemu-uefi-blk-test qemu-cpu-test debug clean help

# Imagen de arranque: LBA 0 etapa 1, LBA 1 etapa 2, LBA KERNEL_LBA el kernel.
all: $(OS_IMAGE)

$(BUILD_DIR):
	mkdir -p $(BUILD_DIR)

$(COPIHUE_DIR)/copihue: | $(BUILD_DIR)
	@echo "Building Copihue compiler @ $(COPIHUE_COMMIT)..."
	rm -rf $(COPIHUE_DIR)
	git init -q $(COPIHUE_DIR)
	git -C $(COPIHUE_DIR) fetch -q --depth 1 $(COPIHUE_REPO) $(COPIHUE_COMMIT)
	git -C $(COPIHUE_DIR) checkout -q FETCH_HEAD
	$(MAKE) -C $(COPIHUE_DIR) copihue

$(BOOTLOADER): $(BOOT_SRC)/boot.lap $(COPIHUE) | $(BUILD_DIR)
	@echo "Compiling stage-1 boot sector with Copihue..."
	@grep -q 'dw $(STAGE2_SECTORS);' $<
	@grep -q 'dw $(STAGE2_ORG), 0;' $<
	@grep -q 'jmp $(STAGE2_ORG)' $<
	$(abspath $(COPIHUE)) --boot -o $@ $<
	@test $$(wc -c < $@ | tr -d ' ') -eq 512
	@test "$$(tail -c 2 $@ | od -An -tx1 | tr -d ' \n')" = "55aa"

# El conteo del DAP sale del tamaño de kernel.bin. Sin este prerequisito
# la etapa 2 podría arrancar con el marcador en cero.
$(STAGE2): $(BOOT_SRC)/stage2.lap $(KERNEL) $(COPIHUE) | $(BUILD_DIR)
	@echo "Compiling stage-2 bootloader with Copihue..."
	@set -eu; \
	  test $(KERNEL_LBA) -eq $$((1 + $(STAGE2_SECTORS))); \
	  grep -q 'dq $(KERNEL_LBA);' $<; \
	  grep -q 'dw 0; // KERNEL_SECTORS' $<; \
	  grep -q '^    dw $(KERNEL_SECTOR_CAP); // KERNEL_SECTOR_CAP$$' $< || { echo "stage2.lap: el tope tiene que ser 'dw $(KERNEL_SECTOR_CAP); // KERNEL_SECTOR_CAP' (KERNEL_IMAGE_MIB=$(KERNEL_IMAGE_MIB))"; exit 1; }; \
	  size=$$(wc -c < $(KERNEL) | tr -d ' '); \
	  sectors=$$(( (size + 511) / 512 )); \
	  echo "kernel.bin: $$size bytes, $$sectors sectors (max $(KERNEL_MAX_SECTORS))"; \
	  test $$sectors -ge 1; \
	  test $$sectors -le $(KERNEL_MAX_SECTORS) || { echo "kernel too large for stage 2"; rm -f $@; exit 1; }; \
	  sed 's/^    dw 0; \/\/ KERNEL_SECTORS$$/    dw '"$$sectors"'; \/\/ KERNEL_SECTORS/' $< > $(BUILD_DIR)/stage2.lap; \
	  grep -q "^    dw $$sectors; // KERNEL_SECTORS$$" $(BUILD_DIR)/stage2.lap; \
	  $(abspath $(COPIHUE)) --flat $(STAGE2_ORG) -o $@ $(BUILD_DIR)/stage2.lap; \
	  st2=$$(wc -c < $@ | tr -d ' '); \
	  echo "stage2.bin: $$st2 bytes (max $$(($(STAGE2_SECTORS) * 512)))"; \
	  test $$st2 -le $$(($(STAGE2_SECTORS) * 512)) || { echo "stage2 too large for its sectors"; rm -f $@; exit 1; }; \
	  lo=$$(printf '%02x' $$((sectors & 255))); \
	  hi=$$(printf '%02x' $$((sectors >> 8))); \
	  hex=$$(od -An -tx1 -v $@ | tr -d ' \n'); \
	  printf '%s\n' "$$hex" | grep -q "1000$${lo}$${hi}000000100900000000000000" || { echo "stage2 DAP does not load $$sectors sectors from LBA $(KERNEL_LBA) to the 0x10000 bounce buffer"; rm -f $@; exit 1; }

# Un solo archivo raíz. Los import de kernel.lap tienen que seguir el orden
# de COPIHUE_KERNEL_SRC (sin contar el propio kernel.lap).
$(KERNEL): $(COPIHUE_KERNEL_SRC) $(COPIHUE) scripts/kimage_end.sh | $(BUILD_DIR)
	@echo "Compiling kernel with Copihue..."
	@set -eu; \
	  root=$(KERNEL_SRC)/copihue/kernel.lap; \
	  prev=0; \
	  for src in $(COPIHUE_KERNEL_SRC); do \
	    base=$$(basename $$src); \
	    if [ "$$base" = kernel.lap ]; then continue; fi; \
	    line=$$(grep -n "^import \"$$base\";" $$root | head -1 | cut -d: -f1); \
	    test -n "$$line" || { echo "$$root does not import $$base"; exit 1; }; \
	    test "$$line" -gt "$$prev" || { echo "import $$base is out of order in $$root"; exit 1; }; \
	    prev=$$line; \
	  done
	@grep -q '^const KERNEL_IMAGE_MIB = $(KERNEL_IMAGE_MIB);' $(KERNEL_SRC)/copihue/paging.lap || { echo "paging.lap no tiene const KERNEL_IMAGE_MIB = $(KERNEL_IMAGE_MIB);"; exit 1; }
ifneq ($(KERNEL_PAD_KIB),)
	@set -eu; \
	  test "$(KERNEL_PAD_KIB)" -gt 0; \
	  sed 's|^import "\([^/"]*\.lap\)";$$|import "$(abspath $(KERNEL_SRC))/copihue/\1";|' $(KERNEL_SRC)/copihue/kernel.lap > $(KERNEL_ROOT); \
	  printf 'import "pad.lap";\n' >> $(KERNEL_ROOT); \
	  printf '// BOOT-02: relleno de prueba, KERNEL_PAD_KIB=%s.\nsection ".data" {\n    data kernel_pad {\n        times %s db 0xA5;\n    }\n}\n' "$(KERNEL_PAD_KIB)" $$(( $(KERNEL_PAD_KIB) * 1024 )) > $(BUILD_DIR)/pad.lap; \
	  echo "kernel: relleno de $(KERNEL_PAD_KIB) KiB en .data ($(KERNEL_ROOT))"
endif
	$(abspath $(COPIHUE)) --flat $(KERNEL_LINK) -S -o $(BUILD_DIR)/kernel.asm $(KERNEL_ROOT)
	nasm -f bin -o $@ $(BUILD_DIR)/kernel.asm
	@set -eu; \
	  size=$$(wc -c < $@ | tr -d ' '); \
	  lay=$$(scripts/kimage_end.sh $@ $(BUILD_DIR)/kernel.asm) || { rm -f $@; exit 1; }; \
	  bss_at=$${lay% *}; bss_end=$${lay#* }; \
	  bss=$$(( bss_end - bss_at )); \
	  end=$$(( $(KERNEL_LOAD_ADDR) + bss_end )); \
	  printf 'kernel.bin: %s bytes, bss %s at 0x%x, image end 0x%x (max 0x%x)\n' "$$size" "$$bss" "$$(( $(KERNEL_LOAD_ADDR) + bss_at ))" "$$end" "$(KERNEL_IMAGE_END)"; \
	  test "$$size" -le $(KERNEL_MAX_BYTES) || { echo "kernel too large for stage 2"; rm -f $@; exit 1; }; \
	  test "$$end" -le $(KERNEL_IMAGE_END) || { echo "kernel image and bss reach 0x$$(printf '%x' $$end), past 0x$$(printf '%x' $(KERNEL_IMAGE_END))"; rm -f $@; exit 1; }

$(OS_IMAGE): $(BOOTLOADER) $(STAGE2) $(KERNEL) | $(BUILD_DIR)
	@echo "Creating OS image..."
	dd if=/dev/zero of=$@ bs=512 count=$(DISK_SECTORS) status=none
	dd if=$(BOOTLOADER) of=$@ conv=notrunc status=none
	dd if=$(STAGE2) of=$@ bs=512 seek=1 conv=notrunc status=none
	dd if=$(KERNEL) of=$@ bs=512 seek=$(KERNEL_LBA) conv=notrunc status=none
	@echo "LapageriaOS v$(VERSION) image created: $@"

$(DATA_IMG): | $(BUILD_DIR)
	dd if=/dev/zero of=$@ bs=512 count=$(DATA_SECTORS) status=none

# Ejecutable de anillo 3. copihue --flat deja el código en hola.bin;
# mkaxe.sh agrega la cabecera AXE1 y genera exec_img.lap. El kernel no
# salta a esos bytes: `exec plant` los escribe con fs_write y `exec`
# los vuelve a leer. Ver docs/exec.md. exec_img.lap no se versiona.
USER_BIN = $(BUILD_DIR)/hola.bin
USER_AXE = $(BUILD_DIR)/hola.axe
EXEC_IMG = $(BUILD_DIR)/exec_img.lap

$(EXEC_IMG): src/user/hola.lap scripts/mkaxe.sh $(COPIHUE) | $(BUILD_DIR)
	$(abspath $(COPIHUE)) --flat 0x400000 -o $(USER_BIN) src/user/hola.lap
	scripts/mkaxe.sh $(USER_BIN) $(USER_AXE) $@

# Programa de varias páginas (EX-01). mkaxe.sh lo deja como AXE1 con su código;
# `exec bigplant` lo reempaca como AXE2 de 3 páginas más bss. Ver docs/exec.md.
GRANDE_BIN = $(BUILD_DIR)/grande.bin
GRANDE_AXE = $(BUILD_DIR)/grande.axe
GRANDE_IMG = $(BUILD_DIR)/grande_img.lap

$(GRANDE_IMG): src/user/grande.lap scripts/mkaxe.sh $(COPIHUE) | $(BUILD_DIR)
	$(abspath $(COPIHUE)) --flat 0x400000 -o $(GRANDE_BIN) src/user/grande.lap
	scripts/mkaxe.sh $(GRANDE_BIN) $(GRANDE_AXE) $@ grande_fill

# Programa de tres páginas (EX-02, EX-05). El compilador (v0.44.2) arma el AXE2
# entero: `copihue --flat 0x400000 --axe2 --sizes`. pag2.lap tiene texto en dos
# páginas (`where` va con align(4096)), los `let` con valor como datos y un
# `let` sin valor como bss, hasta cerrar la tercera página. --sizes se compara
# con scripts/chksizes.sh y mkaxe.sh -a valida la cabecera y deja el .lap.
# `exec axe2plant` lo escribe como pag2.
PAG2_AXE = $(BUILD_DIR)/pag2.axe
PAG2_SIZES = $(BUILD_DIR)/pag2.sizes
PAG2_IMG = $(BUILD_DIR)/pag2_img.lap

$(PAG2_IMG): src/user/pag2.lap scripts/mkaxe.sh scripts/chksizes.sh $(COPIHUE) | $(BUILD_DIR)
	$(abspath $(COPIHUE)) --flat 0x400000 --axe2 --sizes -o $(PAG2_AXE) src/user/pag2.lap > $(PAG2_SIZES)
	scripts/chksizes.sh $(PAG2_SIZES) data=12 bss=4084 text_bytes=8192 image=8204 memsize=12288 entry=0x400000
	scripts/mkaxe.sh -a $(PAG2_AXE) $@ pag2_fill

# Ataques de anillo 3 contra un AXE2 (EX-02). Texto de atk2.lap, una página de
# datos con un `ret` (0xC3) en el byte 0 y "ATK2" en el 16, y bss hasta
# 0x403000: todo sale de dos `let` globales de atk2.lap (EX-05).
# `exec axe2plant` lo escribe como atk2 (y atk2w, con 2 páginas de texto).
ATK2_AXE = $(BUILD_DIR)/atk2.axe
ATK2_SIZES = $(BUILD_DIR)/atk2.sizes
ATK2_IMG = $(BUILD_DIR)/atk2_img.lap

$(ATK2_IMG): src/user/atk2.lap scripts/mkaxe.sh scripts/chksizes.sh $(COPIHUE) | $(BUILD_DIR)
	$(abspath $(COPIHUE)) --flat 0x400000 --axe2 --sizes -o $(ATK2_AXE) src/user/atk2.lap > $(ATK2_SIZES)
	scripts/chksizes.sh $(ATK2_SIZES) data=20 bss=8172 text_bytes=4096 image=4116 memsize=12288 entry=0x400000
	scripts/mkaxe.sh -a $(ATK2_AXE) $@ atk2_fill

# const y align(4096) let (EX-08). cal.lap usa `const N` en `[T; N]` y dos
# `align(4096) let`: `tab` (con valor) en 0x401000 y `zbuf` (bss) en 0x402000.
# --sizes trae data_at y bss_at (v0.44.3): las direcciones se comprueban sin
# correr la imagen. `exec axe2plant` lo escribe como cal; `exec cal` lo corre.
CAL_AXE = $(BUILD_DIR)/cal.axe
CAL_SIZES = $(BUILD_DIR)/cal.sizes
CAL_IMG = $(BUILD_DIR)/cal_img.lap

$(CAL_IMG): src/user/cal.lap scripts/mkaxe.sh scripts/chksizes.sh $(COPIHUE) | $(BUILD_DIR)
	$(abspath $(COPIHUE)) --flat 0x400000 --axe2 --sizes -o $(CAL_AXE) src/user/cal.lap > $(CAL_SIZES)
	scripts/chksizes.sh $(CAL_SIZES) data=8 bss=8 data_at=0x401000 bss_at=0x402000 entry=0x400000
	scripts/mkaxe.sh -a $(CAL_AXE) $@ cal_fill

# El trap de límites de --checked en anillo 3 (EX-15). Con Copihue v0.45.9 cada
# trap de un --flat es un ud2: `exec chk` escribe fuera de un arreglo local y
# tiene que morir con #UD (vector 6) en ese ud2. Es el único programa del árbol
# que se compila con --checked. `exec axe2plant` lo escribe como chk.
CHK_AXE = $(BUILD_DIR)/chk.axe
CHK_SIZES = $(BUILD_DIR)/chk.sizes
CHK_IMG = $(BUILD_DIR)/chk_img.lap

$(CHK_IMG): src/user/chk.lap scripts/mkaxe.sh scripts/chksizes.sh $(COPIHUE) | $(BUILD_DIR)
	$(abspath $(COPIHUE)) --flat 0x400000 --axe2 --checked --sizes -o $(CHK_AXE) src/user/chk.lap > $(CHK_SIZES)
	scripts/chksizes.sh $(CHK_SIZES) data=8 bss=0 text_bytes=4096 image=4104 entry=0x400000 data_at=0x401000
	scripts/mkaxe.sh -a $(CHK_AXE) $@ chk_fill

# Etapa 4: fork, wait y exec desde anillo 3. Cuatro AXE2 del compilador:
# fork (fork con copia y wait), fwait (los bordes de wait), fexec (exec que
# falla y exec de fhijo) y fhijo (la imagen nueva). `fork plant` los escribe
# en el disco; tests/qemu_fork_test.sh los corre. Los datos (`let` con valor)
# van en la página que sigue al texto: data_at=0x401000.
FORK_AXE = $(BUILD_DIR)/fork.axe
FORK_IMG = $(BUILD_DIR)/fork_img.lap
FWAIT_AXE = $(BUILD_DIR)/fwait.axe
FWAIT_IMG = $(BUILD_DIR)/fwait_img.lap
FEXEC_AXE = $(BUILD_DIR)/fexec.axe
FEXEC_IMG = $(BUILD_DIR)/fexec_img.lap
FHIJO_AXE = $(BUILD_DIR)/fhijo.axe
FHIJO_IMG = $(BUILD_DIR)/fhijo_img.lap

$(FORK_IMG): src/user/fork.lap scripts/mkaxe.sh scripts/chksizes.sh $(COPIHUE) | $(BUILD_DIR)
	$(abspath $(COPIHUE)) --flat 0x400000 --axe2 --sizes -o $(FORK_AXE) src/user/fork.lap > $(BUILD_DIR)/fork.sizes
	scripts/chksizes.sh $(BUILD_DIR)/fork.sizes entry=0x400000 data_at=0x401000 data=8
	scripts/mkaxe.sh -a $(FORK_AXE) $@ fork_fill

$(FWAIT_IMG): src/user/fwait.lap scripts/mkaxe.sh scripts/chksizes.sh $(COPIHUE) | $(BUILD_DIR)
	$(abspath $(COPIHUE)) --flat 0x400000 --axe2 --sizes -o $(FWAIT_AXE) src/user/fwait.lap > $(BUILD_DIR)/fwait.sizes
	scripts/chksizes.sh $(BUILD_DIR)/fwait.sizes entry=0x400000 data=0 bss=0 text_bytes=4096 image=4096 memsize=4096
	scripts/mkaxe.sh -a $(FWAIT_AXE) $@ fwait_fill

$(FEXEC_IMG): src/user/fexec.lap scripts/mkaxe.sh scripts/chksizes.sh $(COPIHUE) | $(BUILD_DIR)
	$(abspath $(COPIHUE)) --flat 0x400000 --axe2 --sizes -o $(FEXEC_AXE) src/user/fexec.lap > $(BUILD_DIR)/fexec.sizes
	scripts/chksizes.sh $(BUILD_DIR)/fexec.sizes entry=0x400000 data_at=0x401000 data=64
	scripts/mkaxe.sh -a $(FEXEC_AXE) $@ fexec_fill

$(FHIJO_IMG): src/user/fhijo.lap scripts/mkaxe.sh scripts/chksizes.sh $(COPIHUE) | $(BUILD_DIR)
	$(abspath $(COPIHUE)) --flat 0x400000 --axe2 --sizes -o $(FHIJO_AXE) src/user/fhijo.lap > $(BUILD_DIR)/fhijo.sizes
	scripts/chksizes.sh $(BUILD_DIR)/fhijo.sizes entry=0x400000 data_at=0x401000 data=8
	scripts/mkaxe.sh -a $(FHIJO_AXE) $@ fhijo_fill

# PIN25: regs, los registros que una syscall devuelve a anillo 3. AXE1 del
# compilador (sin datos: el espacio de la foto está en la pila). `fork plant`
# lo escribe como regs; tests/qemu_fork_test.sh lo corre.
REGS_AXE = $(BUILD_DIR)/regs.axe
REGS_IMG = $(BUILD_DIR)/regs_img.lap

$(REGS_IMG): src/user/regs.lap scripts/mkaxe.sh scripts/chksizes.sh $(COPIHUE) | $(BUILD_DIR)
	$(abspath $(COPIHUE)) --flat 0x400000 --axe1 --sizes -o $(REGS_AXE) src/user/regs.lap > $(BUILD_DIR)/regs.sizes
	scripts/chksizes.sh $(BUILD_DIR)/regs.sizes data=0 bss=0 entry=0x400000
	scripts/mkaxe.sh -a $(REGS_AXE) $@ regs_fill

# SCHED: gasta (CPU sin syscalls), ptab (llena la tabla de procesos) y wblk
# (wait bloqueante), AXE2 del compilador. `fork plant` los escribe en el disco;
# tests/qemu_sched_test.sh los corre.
GASTA_AXE = $(BUILD_DIR)/gasta.axe
GASTA_IMG = $(BUILD_DIR)/gasta_img.lap
PTAB_AXE = $(BUILD_DIR)/ptab.axe
PTAB_IMG = $(BUILD_DIR)/ptab_img.lap
WBLK_AXE = $(BUILD_DIR)/wblk.axe
WBLK_IMG = $(BUILD_DIR)/wblk_img.lap

$(GASTA_IMG): src/user/gasta.lap scripts/mkaxe.sh scripts/chksizes.sh $(COPIHUE) | $(BUILD_DIR)
	$(abspath $(COPIHUE)) --flat 0x400000 --axe2 --sizes -o $(GASTA_AXE) src/user/gasta.lap > $(BUILD_DIR)/gasta.sizes
	scripts/chksizes.sh $(BUILD_DIR)/gasta.sizes entry=0x400000 data=0 bss=0
	scripts/mkaxe.sh -a $(GASTA_AXE) $@ gasta_fill

$(PTAB_IMG): src/user/ptab.lap scripts/mkaxe.sh scripts/chksizes.sh $(COPIHUE) | $(BUILD_DIR)
	$(abspath $(COPIHUE)) --flat 0x400000 --axe2 --sizes -o $(PTAB_AXE) src/user/ptab.lap > $(BUILD_DIR)/ptab.sizes
	scripts/chksizes.sh $(BUILD_DIR)/ptab.sizes entry=0x400000
	scripts/mkaxe.sh -a $(PTAB_AXE) $@ ptab_fill

$(WBLK_IMG): src/user/wblk.lap scripts/mkaxe.sh scripts/chksizes.sh $(COPIHUE) | $(BUILD_DIR)
	$(abspath $(COPIHUE)) --flat 0x400000 --axe2 --sizes -o $(WBLK_AXE) src/user/wblk.lap > $(BUILD_DIR)/wblk.sizes
	scripts/chksizes.sh $(BUILD_DIR)/wblk.sizes entry=0x400000
	scripts/mkaxe.sh -a $(WBLK_AXE) $@ wblk_fill

# SHELL-PREEMPT: fsw (el fs desde una zona mientras el shell también lo usa),
# AXE2 del compilador. `fork plant` lo escribe; tests/qemu_shellpreempt_test.sh
# (ZONA-QUOTA-01: el modo q, tests/qemu_zquota_test.sh).
FSW_AXE = $(BUILD_DIR)/fsw.axe
FSW_IMG = $(BUILD_DIR)/fsw_img.lap

$(FSW_IMG): src/user/fsw.lap scripts/mkaxe.sh scripts/chksizes.sh $(COPIHUE) | $(BUILD_DIR)
	$(abspath $(COPIHUE)) --flat 0x400000 --axe2 --sizes -o $(FSW_AXE) src/user/fsw.lap > $(BUILD_DIR)/fsw.sizes
	scripts/chksizes.sh $(BUILD_DIR)/fsw.sizes entry=0x400000
	scripts/mkaxe.sh -a $(FSW_AXE) $@ fsw_fill

# SHELL-PREEMPT: falla (muere por un #PF de anillo 3 sin tocar fs ni zonas).
FALLA_AXE = $(BUILD_DIR)/falla.axe
FALLA_IMG = $(BUILD_DIR)/falla_img.lap

$(FALLA_IMG): src/user/falla.lap scripts/mkaxe.sh scripts/chksizes.sh $(COPIHUE) | $(BUILD_DIR)
	$(abspath $(COPIHUE)) --flat 0x400000 --axe2 --sizes -o $(FALLA_AXE) src/user/falla.lap > $(BUILD_DIR)/falla.sizes
	scripts/chksizes.sh $(BUILD_DIR)/falla.sizes entry=0x400000 data=0 bss=0
	scripts/mkaxe.sh -a $(FALLA_AXE) $@ falla_fill

# MEM-SEC-01: pruebas de W^X y guardas desde anillo 3 (AXE2 del compilador).
# msnx ejecuta su pila, mswx escribe su .text, msguard desborda la pila hasta
# la guarda (hijo de fork y padre) y msmap pide W+X y la guarda al mapeador
# (syscall 36). `memsec plant` los escribe en la raíz; tests/qemu_memsec01_test.sh
# los corre. Texto de una página, sin datos ni bss.
MEMSEC_PROGS = msnx mswx msguard msmap
MEMSEC_IMGS = $(patsubst %,$(BUILD_DIR)/%_img.lap,$(MEMSEC_PROGS))

$(BUILD_DIR)/ms%_img.lap: src/user/ms%.lap scripts/mkaxe.sh scripts/chksizes.sh $(COPIHUE) | $(BUILD_DIR)
	$(abspath $(COPIHUE)) --flat 0x400000 --axe2 --sizes -o $(BUILD_DIR)/ms$*.axe $< > $(BUILD_DIR)/ms$*.sizes
	scripts/chksizes.sh $(BUILD_DIR)/ms$*.sizes entry=0x400000 data=0 bss=0 text_bytes=4096 memsize=4096
	scripts/mkaxe.sh -a $(BUILD_DIR)/ms$*.axe $@ ms$*_fill

# COW-01: cow (copia en escritura tras fork en la zona global: refcount,
# escrituras de anillo 3 y de anillo 0, fork múltiple y anidado, sin fugas) y
# cowq (la cuota de la zona al copiar). AXE2 del compilador. `fork plant` los
# escribe; tests/qemu_cow_test.sh los corre. cow tiene `val` en la página de
# datos y `kbuf` sola en la de bss (align(4096)).
COW_AXE = $(BUILD_DIR)/cow.axe
COW_IMG = $(BUILD_DIR)/cow_img.lap
COWQ_AXE = $(BUILD_DIR)/cowq.axe
COWQ_IMG = $(BUILD_DIR)/cowq_img.lap

$(COW_IMG): src/user/cow.lap scripts/mkaxe.sh scripts/chksizes.sh $(COPIHUE) | $(BUILD_DIR)
	$(abspath $(COPIHUE)) --flat 0x400000 --axe2 --sizes -o $(COW_AXE) src/user/cow.lap > $(BUILD_DIR)/cow.sizes
	scripts/chksizes.sh $(BUILD_DIR)/cow.sizes entry=0x400000 data_at=0x401000 bss_at=0x402000 bss=4096
	scripts/mkaxe.sh -a $(COW_AXE) $@ cow_fill

$(COWQ_IMG): src/user/cowq.lap scripts/mkaxe.sh scripts/chksizes.sh $(COPIHUE) | $(BUILD_DIR)
	$(abspath $(COPIHUE)) --flat 0x400000 --axe2 --sizes -o $(COWQ_AXE) src/user/cowq.lap > $(BUILD_DIR)/cowq.sizes
	scripts/chksizes.sh $(BUILD_DIR)/cowq.sizes entry=0x400000 data_at=0x401000
	scripts/mkaxe.sh -a $(COWQ_AXE) $@ cowq_fill

# Programa de la zona. Misma cabecera AXE1; zone plant lo escribe como ztest.
ZONE_BIN = $(BUILD_DIR)/zona.bin
ZONE_AXE = $(BUILD_DIR)/zona.axe
ZONE_IMG = $(BUILD_DIR)/zone_img.lap

$(ZONE_IMG): src/user/zona.lap scripts/mkaxe.sh $(COPIHUE) | $(BUILD_DIR)
	$(abspath $(COPIHUE)) --flat 0x400000 -o $(ZONE_BIN) src/user/zona.lap
	scripts/mkaxe.sh $(ZONE_BIN) $(ZONE_AXE) $@ zone_fill

# Programa de ataque de la zona (SG-01 parte 2). `zone atk` lo escribe
# como zatk. Ver docs/zonas.md.
#
# EX-08: el compilador (v0.44.3) arma el AXE1 entero con `--axe1` (cabecera de
# 16 bytes, tamaño, entrada). scripts/chksizes.sh compara --sizes y
# `mkaxe.sh -a` valida la cabecera y deja el .lap. zatk no tiene `let` globales:
# data=0 y bss=0 (la cabecera AXE1 no separa texto y datos).
ATK_AXE = $(BUILD_DIR)/ataque.axe
ATK_SIZES = $(BUILD_DIR)/ataque.sizes
ATK_IMG = $(BUILD_DIR)/atk_img.lap

$(ATK_IMG): src/user/ataque.lap scripts/mkaxe.sh scripts/chksizes.sh $(COPIHUE) | $(BUILD_DIR)
	$(abspath $(COPIHUE)) --flat 0x400000 --axe1 --sizes -o $(ATK_AXE) src/user/ataque.lap > $(ATK_SIZES)
	scripts/chksizes.sh $(ATK_SIZES) data=0 bss=0 entry=0x400000
	scripts/mkaxe.sh -a $(ATK_AXE) $@ atk_fill

# Programa de pares de zonas (OB-02). `zone par` lo escribe como par y
# `zone pair za zb par` corre dos copias a la vez, una en cada zona.
# Ver docs/zonas.md.
PAR_BIN = $(BUILD_DIR)/par.bin
PAR_AXE = $(BUILD_DIR)/par.axe
PAR_IMG = $(BUILD_DIR)/par_img.lap

$(PAR_IMG): src/user/par.lap scripts/mkaxe.sh $(COPIHUE) | $(BUILD_DIR)
	$(abspath $(COPIHUE)) --flat 0x400000 -o $(PAR_BIN) src/user/par.lap
	scripts/mkaxe.sh $(PAR_BIN) $(PAR_AXE) $@ par_fill

# Programa de la prueba de cuota de CPU (OB-03), salido de par: `zone parcpu`
# lo escribe como parcpu y `zone pair za zb parcpu` corre dos copias.
PARCPU_BIN = $(BUILD_DIR)/parcpu.bin
PARCPU_AXE = $(BUILD_DIR)/parcpu.axe
PARCPU_IMG = $(BUILD_DIR)/parcpu_img.lap

$(PARCPU_IMG): src/user/parcpu.lap scripts/mkaxe.sh $(COPIHUE) | $(BUILD_DIR)
	$(abspath $(COPIHUE)) --flat 0x400000 -o $(PARCPU_BIN) src/user/parcpu.lap
	scripts/mkaxe.sh $(PARCPU_BIN) $(PARCPU_AXE) $@ parcpu_fill

# Programa de control de zonas con manifiesto (ZONAS-01): la syscall 32
# zone_ctl desde la zona global. AXE2 del compilador; `zone ctl` lo escribe
# como zctl y tests/qemu_zones_test.sh lo corre con `exec zctl`.
ZCTL_AXE = $(BUILD_DIR)/zctl.axe
ZCTL_IMG = $(BUILD_DIR)/zctl_img.lap

$(ZCTL_IMG): src/user/zctl.lap scripts/mkaxe.sh scripts/chksizes.sh $(COPIHUE) | $(BUILD_DIR)
	$(abspath $(COPIHUE)) --flat 0x400000 --axe2 --sizes -o $(ZCTL_AXE) src/user/zctl.lap > $(BUILD_DIR)/zctl.sizes
	scripts/chksizes.sh $(BUILD_DIR)/zctl.sizes entry=0x400000
	scripts/mkaxe.sh -a $(ZCTL_AXE) $@ zctl_fill

# ZONAS-IP: la red de una zona con IP propia (bind/listen a la IP de la zona,
# a una ajena, zona sin IP). AXE2 del compilador; `zone red` lo escribe como
# zred y tests/qemu_zoneip_test.sh lo corre como programa de un manifiesto.
ZRED_AXE = $(BUILD_DIR)/zred.axe
ZRED_IMG = $(BUILD_DIR)/zred_img.lap

$(ZRED_IMG): src/user/zred.lap scripts/mkaxe.sh scripts/chksizes.sh $(COPIHUE) | $(BUILD_DIR)
	$(abspath $(COPIHUE)) --flat 0x400000 --axe2 --sizes -o $(ZRED_AXE) src/user/zred.lap > $(BUILD_DIR)/zred.sizes
	scripts/chksizes.sh $(BUILD_DIR)/zred.sizes entry=0x400000
	scripts/mkaxe.sh -a $(ZRED_AXE) $@ zred_fill

# ZONA-NET-01: eco UDP de una zona con IP exclusiva (`zone ip`), con la
# etiqueta de su raíz en cada respuesta. AXE2 del compilador; `zone eco` lo
# escribe como zeco y tests/qemu_zonanet01_test.sh lo corre en dos zonas a la vez.
ZECO_AXE = $(BUILD_DIR)/zeco.axe
ZECO_IMG = $(BUILD_DIR)/zeco_img.lap

$(ZECO_IMG): src/user/zeco.lap scripts/mkaxe.sh scripts/chksizes.sh $(COPIHUE) | $(BUILD_DIR)
	$(abspath $(COPIHUE)) --flat 0x400000 --axe2 --sizes -o $(ZECO_AXE) src/user/zeco.lap > $(BUILD_DIR)/zeco.sizes
	scripts/chksizes.sh $(BUILD_DIR)/zeco.sizes entry=0x400000
	scripts/mkaxe.sh -a $(ZECO_AXE) $@ zeco_fill

# ZONA-PERSIST-01: una zona contra los manifiestos guardados en /etc/zonas (leer
# y escribir fuera de su raíz) y el archivo que dejó el arranque anterior.
# AXE2 del compilador; `zone pget` lo escribe como zpget y
# tests/qemu_zpersist_test.sh lo corre como programa de la zona pz.
ZPGET_AXE = $(BUILD_DIR)/zpget.axe
ZPGET_IMG = $(BUILD_DIR)/zpget_img.lap

$(ZPGET_IMG): src/user/zpget.lap scripts/mkaxe.sh scripts/chksizes.sh $(COPIHUE) | $(BUILD_DIR)
	$(abspath $(COPIHUE)) --flat 0x400000 --axe2 --sizes -o $(ZPGET_AXE) src/user/zpget.lap > $(BUILD_DIR)/zpget.sizes
	scripts/chksizes.sh $(BUILD_DIR)/zpget.sizes entry=0x400000
	scripts/mkaxe.sh -a $(ZPGET_AXE) $@ zpget_fill

# Programa de eco UDP de anillo 3 (RD-01). `udp plant` lo escribe como
# udpeco. Ver docs/red.md.
UDPECO_BIN = $(BUILD_DIR)/udpeco.bin
UDPECO_AXE = $(BUILD_DIR)/udpeco.axe
UDPECO_IMG = $(BUILD_DIR)/udpeco_img.lap

$(UDPECO_IMG): src/user/udpeco.lap scripts/mkaxe.sh $(COPIHUE) | $(BUILD_DIR)
	$(abspath $(COPIHUE)) --flat 0x400000 -o $(UDPECO_BIN) src/user/udpeco.lap
	scripts/mkaxe.sh $(UDPECO_BIN) $(UDPECO_AXE) $@ udpeco_fill

# Eco con dos sockets y prueba de recv con plazo y ráfaga (RD-01 parte 2).
# `udp plant` los escribe como udpdos y udpwait.
UDPDOS_BIN = $(BUILD_DIR)/udpdos.bin
UDPDOS_AXE = $(BUILD_DIR)/udpdos.axe
UDPDOS_IMG = $(BUILD_DIR)/udpdos_img.lap

$(UDPDOS_IMG): src/user/udpdos.lap scripts/mkaxe.sh $(COPIHUE) | $(BUILD_DIR)
	$(abspath $(COPIHUE)) --flat 0x400000 -o $(UDPDOS_BIN) src/user/udpdos.lap
	scripts/mkaxe.sh $(UDPDOS_BIN) $(UDPDOS_AXE) $@ udpdos_fill

UDPWAIT_BIN = $(BUILD_DIR)/udpwait.bin
UDPWAIT_AXE = $(BUILD_DIR)/udpwait.axe
UDPWAIT_IMG = $(BUILD_DIR)/udpwait_img.lap

$(UDPWAIT_IMG): src/user/udpwait.lap scripts/mkaxe.sh $(COPIHUE) | $(BUILD_DIR)
	$(abspath $(COPIHUE)) --flat 0x400000 -o $(UDPWAIT_BIN) src/user/udpwait.lap
	scripts/mkaxe.sh $(UDPWAIT_BIN) $(UDPWAIT_AXE) $@ udpwait_fill

# Servidor de eco y cliente TCP de anillo 3 (RD-02). `tcp plant` los escribe
# como tcpeco y tcpcli. Ver docs/red.md.
TCPECO_BIN = $(BUILD_DIR)/tcpeco.bin
TCPECO_AXE = $(BUILD_DIR)/tcpeco.axe
TCPECO_IMG = $(BUILD_DIR)/tcpeco_img.lap

$(TCPECO_IMG): src/user/tcpeco.lap scripts/mkaxe.sh $(COPIHUE) | $(BUILD_DIR)
	$(abspath $(COPIHUE)) --flat 0x400000 -o $(TCPECO_BIN) src/user/tcpeco.lap
	scripts/mkaxe.sh $(TCPECO_BIN) $(TCPECO_AXE) $@ tcpeco_fill

TCPCLI_BIN = $(BUILD_DIR)/tcpcli.bin
TCPCLI_AXE = $(BUILD_DIR)/tcpcli.axe
TCPCLI_IMG = $(BUILD_DIR)/tcpcli_img.lap

$(TCPCLI_IMG): src/user/tcpcli.lap scripts/mkaxe.sh $(COPIHUE) | $(BUILD_DIR)
	$(abspath $(COPIHUE)) --flat 0x400000 -o $(TCPCLI_BIN) src/user/tcpcli.lap
	scripts/mkaxe.sh $(TCPCLI_BIN) $(TCPCLI_AXE) $@ tcpcli_fill

# Eco con varias conexiones a la vez y acaparador de bloques (RD-03).
# `tcp plant` los escribe como tcpmulti y tcphog. Ver docs/red.md.
TCPMULTI_BIN = $(BUILD_DIR)/tcpmulti.bin
TCPMULTI_AXE = $(BUILD_DIR)/tcpmulti.axe
TCPMULTI_IMG = $(BUILD_DIR)/tcpmulti_img.lap

$(TCPMULTI_IMG): src/user/tcpmulti.lap scripts/mkaxe.sh $(COPIHUE) | $(BUILD_DIR)
	$(abspath $(COPIHUE)) --flat 0x400000 -o $(TCPMULTI_BIN) src/user/tcpmulti.lap
	scripts/mkaxe.sh $(TCPMULTI_BIN) $(TCPMULTI_AXE) $@ tcpmulti_fill

TCPHOG_BIN = $(BUILD_DIR)/tcphog.bin
TCPHOG_AXE = $(BUILD_DIR)/tcphog.axe
TCPHOG_IMG = $(BUILD_DIR)/tcphog_img.lap

$(TCPHOG_IMG): src/user/tcphog.lap scripts/mkaxe.sh $(COPIHUE) | $(BUILD_DIR)
	$(abspath $(COPIHUE)) --flat 0x400000 -o $(TCPHOG_BIN) src/user/tcphog.lap
	scripts/mkaxe.sh $(TCPHOG_BIN) $(TCPHOG_AXE) $@ tcphog_fill

# Emisor TCP de 32 KiB en trozos de 256 (EX-04): da muchos segmentos en vuelo
# para la prueba de retransmisión rápida. `tcp plant` lo escribe como tcpsnd.
TCPSND_BIN = $(BUILD_DIR)/tcpsnd.bin
TCPSND_AXE = $(BUILD_DIR)/tcpsnd.axe
TCPSND_IMG = $(BUILD_DIR)/tcpsnd_img.lap

$(TCPSND_IMG): src/user/tcpsnd.lap scripts/mkaxe.sh $(COPIHUE) | $(BUILD_DIR)
	$(abspath $(COPIHUE)) --flat 0x400000 -o $(TCPSND_BIN) src/user/tcpsnd.lap
	scripts/mkaxe.sh $(TCPSND_BIN) $(TCPSND_AXE) $@ tcpsnd_fill

# Servidor HTTP/1.0 de anillo 3 (WEB): un AXE2 del compilador, con --checked
# (lee peticiones de la red). `tcp plant` lo escribe como httpd; `exec httpd`.
# Ver docs/red.md, «Servidor HTTP».
HTTPD_AXE = $(BUILD_DIR)/httpd.axe
HTTPD_SIZES = $(BUILD_DIR)/httpd.sizes
HTTPD_IMG = $(BUILD_DIR)/httpd_img.lap

$(HTTPD_IMG): src/user/httpd.lap scripts/mkaxe.sh scripts/chksizes.sh $(COPIHUE) | $(BUILD_DIR)
	$(abspath $(COPIHUE)) --flat 0x400000 --axe2 --checked --sizes -o $(HTTPD_AXE) src/user/httpd.lap > $(HTTPD_SIZES)
	scripts/chksizes.sh $(HTTPD_SIZES) entry=0x400000
	scripts/mkaxe.sh -a $(HTTPD_AXE) $@ httpd_fill

# Programa de trazas de anillo 3 (OB-01). `trace plant` lo escribe como
# traza y `traza ...` lo corre. Ver docs/trace.md.
TRAZA_BIN = $(BUILD_DIR)/traza.bin
TRAZA_AXE = $(BUILD_DIR)/traza.axe
TRAZA_IMG = $(BUILD_DIR)/traza_img.lap

$(TRAZA_IMG): src/user/traza.lap scripts/mkaxe.sh $(COPIHUE) | $(BUILD_DIR)
	$(abspath $(COPIHUE)) --flat 0x400000 -o $(TRAZA_BIN) src/user/traza.lap
	scripts/mkaxe.sh $(TRAZA_BIN) $(TRAZA_AXE) $@ traza_fill

# DTRACE-01: dtz, el trazador desde anillo 3 (bordes de las syscalls 23 y 24 en
# la global; negación y syscalls conocidas en una zona). AXE2 del compilador;
# `trace plant` lo escribe como dtz y tests/qemu_dtrace_test.sh lo corre.
DTZ_AXE = $(BUILD_DIR)/dtz.axe
DTZ_IMG = $(BUILD_DIR)/dtz_img.lap

$(DTZ_IMG): src/user/dtz.lap scripts/mkaxe.sh scripts/chksizes.sh $(COPIHUE) | $(BUILD_DIR)
	$(abspath $(COPIHUE)) --flat 0x400000 --axe2 --sizes -o $(DTZ_AXE) src/user/dtz.lap > $(BUILD_DIR)/dtz.sizes
	scripts/chksizes.sh $(BUILD_DIR)/dtz.sizes entry=0x400000 data_at=0x401000
	scripts/mkaxe.sh -a $(DTZ_AXE) $@ dtz_fill

# DTRACE-02: dag, las agregaciones del trazador desde anillo 3 (ops 9 y 10 de la
# syscall 23: bordes en la global, -70 en una zona). AXE2 del compilador;
# `trace plant` lo escribe como dag y tests/qemu_dtrace2_test.sh lo corre.
DAG_AXE = $(BUILD_DIR)/dag.axe
DAG_IMG = $(BUILD_DIR)/dag_img.lap

$(DAG_IMG): src/user/dag.lap scripts/mkaxe.sh scripts/chksizes.sh $(COPIHUE) | $(BUILD_DIR)
	$(abspath $(COPIHUE)) --flat 0x400000 --axe2 --sizes -o $(DAG_AXE) src/user/dag.lap > $(BUILD_DIR)/dag.sizes
	scripts/chksizes.sh $(BUILD_DIR)/dag.sizes entry=0x400000 data_at=0x401000
	scripts/mkaxe.sh -a $(DAG_AXE) $@ dag_fill

# RED-05: sockets heredados en fork con conteo de referencias. rsrv (servidor
# TCP con accept + fork), rudp (un socket UDP en padre e hijo), rciclo (ciclos
# de fork, close, salida, fallo y exec sin fugas; el tope SOCK_REFMAX), rzona
# (accept + fork dentro de una zona con IP exclusiva) y rsalta (un socket
# heredado no cruza de zona). AXE2 del compilador; `net plant` los escribe y
# tests/qemu_red05_test.sh los corre.
RSRV_AXE = $(BUILD_DIR)/rsrv.axe
RSRV_IMG = $(BUILD_DIR)/rsrv_img.lap
RUDP_AXE = $(BUILD_DIR)/rudp.axe
RUDP_IMG = $(BUILD_DIR)/rudp_img.lap
RCICLO_AXE = $(BUILD_DIR)/rciclo.axe
RCICLO_IMG = $(BUILD_DIR)/rciclo_img.lap
RZONA_AXE = $(BUILD_DIR)/rzona.axe
RZONA_IMG = $(BUILD_DIR)/rzona_img.lap
RSALTA_AXE = $(BUILD_DIR)/rsalta.axe
RSALTA_IMG = $(BUILD_DIR)/rsalta_img.lap

$(RSRV_IMG): src/user/rsrv.lap scripts/mkaxe.sh scripts/chksizes.sh $(COPIHUE) | $(BUILD_DIR)
	$(abspath $(COPIHUE)) --flat 0x400000 --axe2 --sizes -o $(RSRV_AXE) src/user/rsrv.lap > $(BUILD_DIR)/rsrv.sizes
	scripts/chksizes.sh $(BUILD_DIR)/rsrv.sizes entry=0x400000
	scripts/mkaxe.sh -a $(RSRV_AXE) $@ rsrv_fill

$(RUDP_IMG): src/user/rudp.lap scripts/mkaxe.sh scripts/chksizes.sh $(COPIHUE) | $(BUILD_DIR)
	$(abspath $(COPIHUE)) --flat 0x400000 --axe2 --sizes -o $(RUDP_AXE) src/user/rudp.lap > $(BUILD_DIR)/rudp.sizes
	scripts/chksizes.sh $(BUILD_DIR)/rudp.sizes entry=0x400000
	scripts/mkaxe.sh -a $(RUDP_AXE) $@ rudp_fill

$(RCICLO_IMG): src/user/rciclo.lap scripts/mkaxe.sh scripts/chksizes.sh $(COPIHUE) | $(BUILD_DIR)
	$(abspath $(COPIHUE)) --flat 0x400000 --axe2 --sizes -o $(RCICLO_AXE) src/user/rciclo.lap > $(BUILD_DIR)/rciclo.sizes
	scripts/chksizes.sh $(BUILD_DIR)/rciclo.sizes entry=0x400000
	scripts/mkaxe.sh -a $(RCICLO_AXE) $@ rciclo_fill

$(RZONA_IMG): src/user/rzona.lap scripts/mkaxe.sh scripts/chksizes.sh $(COPIHUE) | $(BUILD_DIR)
	$(abspath $(COPIHUE)) --flat 0x400000 --axe2 --sizes -o $(RZONA_AXE) src/user/rzona.lap > $(BUILD_DIR)/rzona.sizes
	scripts/chksizes.sh $(BUILD_DIR)/rzona.sizes entry=0x400000
	scripts/mkaxe.sh -a $(RZONA_AXE) $@ rzona_fill

$(RSALTA_IMG): src/user/rsalta.lap scripts/mkaxe.sh scripts/chksizes.sh $(COPIHUE) | $(BUILD_DIR)
	$(abspath $(COPIHUE)) --flat 0x400000 --axe2 --sizes -o $(RSALTA_AXE) src/user/rsalta.lap > $(BUILD_DIR)/rsalta.sizes
	scripts/chksizes.sh $(BUILD_DIR)/rsalta.sizes entry=0x400000
	scripts/mkaxe.sh -a $(RSALTA_AXE) $@ rsalta_fill

# Agrupa todas las imágenes de usuario (*_img.lap) en un único archivo para
# que kernel.lap se mantenga muy por debajo del tope de 64 fuentes de Copihue.
USER_IMG_SRCS = \
	$(EXEC_IMG) $(GRANDE_IMG) $(PAG2_IMG) $(ATK2_IMG) $(CAL_IMG) $(CHK_IMG) \
	$(FORK_IMG) $(FWAIT_IMG) $(FEXEC_IMG) $(FHIJO_IMG) $(REGS_IMG) $(GASTA_IMG) \
	$(PTAB_IMG) $(WBLK_IMG) $(FSW_IMG) $(FALLA_IMG) $(COW_IMG) $(COWQ_IMG) \
	$(ZONE_IMG) $(ATK_IMG) $(PAR_IMG) $(PARCPU_IMG) $(ZCTL_IMG) $(ZRED_IMG) $(ZECO_IMG) \
	$(ZPGET_IMG) $(UDPECO_IMG) $(UDPDOS_IMG) $(UDPWAIT_IMG) $(TCPECO_IMG) $(TCPCLI_IMG) \
	$(TCPMULTI_IMG) $(TCPHOG_IMG) $(TCPSND_IMG) $(HTTPD_IMG) $(TRAZA_IMG) $(DTZ_IMG) \
	$(DAG_IMG) $(RSRV_IMG) $(RUDP_IMG) $(RCICLO_IMG) $(RZONA_IMG) $(RSALTA_IMG) \
	$(MEMSEC_IMGS)

$(USER_IMGS): $(USER_IMG_SRCS) | $(BUILD_DIR)
	cat $(USER_IMG_SRCS) > $@.tmp && mv $@.tmp $@

# UEFI (HR-01 stub, HR-02 cargador). Una aplicación EFI en Copihue
# (src/uefi/loader.lap) envuelta en PE32+ por src/uefi/pe.asm. Lee kernel.bin de
# la ESP, sale de los servicios de arranque y salta al kernel; ver
# docs/hr02-uefi-ahci.md. Se compila con --flat 0x1000 --pic (RVA de .text) y es
# independiente de la posición. La ESP es un directorio (fat:rw:), sin mkfs.
UEFI_DIR = $(BUILD_DIR)/uefi
UEFI_STUB = $(UEFI_DIR)/loader.bin
UEFI_ESP = $(UEFI_DIR)/esp
UEFI_EFI = $(UEFI_ESP)/EFI/BOOT/BOOTX64.EFI
UEFI_KERNEL = $(UEFI_ESP)/kernel.bin

# Firmware: OVMF_CODE (+ OVMF_VARS) o OVMF_BIOS a mano, o la primera ruta conocida.
OVMF_CODE ?= $(firstword $(wildcard \
    /opt/homebrew/share/qemu/edk2-x86_64-code.fd \
    /usr/local/share/qemu/edk2-x86_64-code.fd \
    /usr/share/qemu/edk2-x86_64-code.fd \
    /usr/share/OVMF/OVMF_CODE_4M.fd \
    /usr/share/OVMF/OVMF_CODE.fd \
    /usr/share/edk2/ovmf/OVMF_CODE.fd \
    /usr/share/edk2/x64/OVMF_CODE.4m.fd))
OVMF_VARS ?= $(firstword $(wildcard \
    /usr/share/OVMF/OVMF_VARS_4M.fd \
    /usr/share/OVMF/OVMF_VARS.fd \
    /usr/share/edk2/ovmf/OVMF_VARS.fd \
    /usr/share/edk2/x64/OVMF_VARS.4m.fd))
OVMF_BIOS ?=
export OVMF_CODE OVMF_VARS OVMF_BIOS

# Qué firmware eligió el Makefile (lo imprime el job de CI antes de las pruebas).
ovmf-info:
	@echo "OVMF_CODE=$(OVMF_CODE)"; echo "OVMF_VARS=$(OVMF_VARS)"; echo "OVMF_BIOS=$(OVMF_BIOS)"

$(UEFI_STUB): src/uefi/loader.lap $(COPIHUE) | $(BUILD_DIR)
	@grep -q '^const KERNEL_IMAGE_MIB = $(KERNEL_IMAGE_MIB);' $< || { echo "loader.lap no tiene const KERNEL_IMAGE_MIB = $(KERNEL_IMAGE_MIB);"; exit 1; }
	mkdir -p $(UEFI_DIR)
	$(abspath $(COPIHUE)) --flat 0x1000 --pic -S -o $(UEFI_DIR)/loader.asm $<
	$(abspath $(COPIHUE)) --flat 0x1000 --pic -o $@ $<
	@test $$(wc -c < $@ | tr -d ' ') -le 32768 || { echo "uefi loader: pasa de 32 KiB"; rm -f $@; exit 1; }

$(UEFI_EFI): $(UEFI_STUB) src/uefi/pe.asm
	mkdir -p $(dir $@)
	@set -eu; \
	  size=$$(wc -c < $(UEFI_STUB) | tr -d ' '); \
	  raw=$$(( (size + 511) / 512 * 512 )); \
	  echo "uefi loader: $$size bytes (.text $$raw en el archivo)"; \
	  nasm -f bin -DSTUB_FILE='"$(UEFI_STUB)"' -DSTUB_SIZE=$$size -DTEXT_RAW=$$raw -o $@ src/uefi/pe.asm

# kernel.bin en la raíz de la ESP: el mismo binario plano del camino BIOS.
$(UEFI_KERNEL): $(KERNEL)
	mkdir -p $(UEFI_ESP)
	cp $(KERNEL) $@

# build/uefi/esp/EFI/BOOT/BOOTX64.EFI y build/uefi/esp/kernel.bin
uefi-image: $(UEFI_EFI) $(UEFI_KERNEL)

# Comprobación estática del PE32+ (sin QEMU ni OVMF). Entra en qemu-test.
uefi-pe-test: $(UEFI_EFI)
	bash $(TESTS_DIR)/uefi_pe_test.sh $(UEFI_EFI) $(UEFI_STUB) $(UEFI_DIR)/loader.asm

# Arranca el cargador y el kernel en QEMU con OVMF. Falla con un mensaje claro si no hay firmware.
qemu-uefi-check:
	@if [ -z "$(OVMF_CODE)$(OVMF_BIOS)" ]; then \
	  echo "qemu-uefi: no encuentro firmware UEFI (OVMF/EDK2)."; \
	  echo "  Instálalo y pasa OVMF_CODE=/ruta/OVMF_CODE.fd [OVMF_VARS=/ruta/OVMF_VARS.fd]"; \
	  echo "  o OVMF_BIOS=/ruta/OVMF.fd. Ver docs/hr02-uefi-ahci.md."; \
	  exit 1; \
	fi

qemu-uefi: qemu-uefi-check $(UEFI_EFI) $(UEFI_KERNEL)
	@set -eu; \
	  if [ -n "$(OVMF_BIOS)" ]; then fw="-bios $(OVMF_BIOS)"; \
	  else \
	    fw="-drive if=pflash,format=raw,unit=0,readonly=on,file=$(OVMF_CODE)"; \
	    if [ -n "$(OVMF_VARS)" ]; then cp "$(OVMF_VARS)" $(UEFI_DIR)/vars.fd; fw="$$fw -drive if=pflash,format=raw,unit=1,file=$(UEFI_DIR)/vars.fd"; fi; \
	  fi; \
	  qemu-system-$(ARCH) -machine q35 -m 256 $$fw -drive format=raw,file=fat:rw:$(UEFI_ESP) -net none -nographic -no-reboot

qemu-uefi-test: qemu-uefi-check $(UEFI_EFI) $(UEFI_KERNEL)
	bash $(TESTS_DIR)/qemu_uefi_test.sh $(UEFI_ESP)

# HR-03: bajo UEFI (q35, sin IDE) disk y fs por AHCI a través de blk.lap.
qemu-uefi-blk-test: qemu-uefi-check $(UEFI_EFI) $(UEFI_KERNEL)
	bash $(TESTS_DIR)/qemu_uefi_blk_test.sh $(UEFI_ESP)

# Consola curses: QEMU entrega el teclado al controlador PS/2 que lee el shell.
qemu: $(OS_IMAGE) $(DATA_IMG)
	qemu-system-$(ARCH) $(QEMU_CPU) $(QEMU_DRIVES) -display curses

# tests/qemu_shell_test.sh exige qemu-system-x86_64 y socat.
# El disco de datos se reescribe en cada corrida: la prueba no depende
# de lo que haya quedado de la anterior.
qemu-test: $(OS_IMAGE)
	$(TESTS_DIR)/mkaxe_test.sh
	dd if=/dev/zero of=$(DATA_IMG) bs=512 count=$(DATA_SECTORS) status=none
	$(TESTS_DIR)/qemu_shell_test.sh $(OS_IMAGE)
	$(TESTS_DIR)/qemu_vm_test.sh $(OS_IMAGE)
	$(TESTS_DIR)/qemu_udp_test.sh $(OS_IMAGE)
	$(TESTS_DIR)/qemu_big_test.sh $(OS_IMAGE)
	$(TESTS_DIR)/qemu_axe2_test.sh $(OS_IMAGE)
	$(TESTS_DIR)/qemu_atk1_test.sh $(OS_IMAGE)
	$(TESTS_DIR)/qemu_tcp_test.sh $(OS_IMAGE)
	$(TESTS_DIR)/qemu_http_test.sh $(OS_IMAGE)
	$(TESTS_DIR)/qemu_http02_test.sh $(OS_IMAGE)
	$(TESTS_DIR)/qemu_http03_test.sh $(OS_IMAGE)
	$(TESTS_DIR)/qemu_fast_test.sh $(OS_IMAGE)
	$(TESTS_DIR)/qemu_burst_test.sh $(OS_IMAGE)
	$(TESTS_DIR)/qemu_trace_test.sh $(OS_IMAGE)
	$(TESTS_DIR)/qemu_dtrace_test.sh $(OS_IMAGE)
	$(TESTS_DIR)/qemu_dtrace2_test.sh $(OS_IMAGE)
	$(TESTS_DIR)/qemu_zswitch_test.sh $(OS_IMAGE)
	$(TESTS_DIR)/qemu_iso_test.sh $(OS_IMAGE)
	$(TESTS_DIR)/qemu_fs2_test.sh $(OS_IMAGE)
	$(TESTS_DIR)/qemu_fs3_test.sh $(OS_IMAGE)
	$(TESTS_DIR)/qemu_fs03_test.sh $(OS_IMAGE)
	$(TESTS_DIR)/qemu_fs04_test.sh $(OS_IMAGE)
	$(TESTS_DIR)/qemu_fs05_test.sh $(OS_IMAGE)
	$(TESTS_DIR)/qemu_fs06_test.sh $(OS_IMAGE)
	$(TESTS_DIR)/qemu_ata_test.sh $(OS_IMAGE)
	$(TESTS_DIR)/qemu_ahci_test.sh $(OS_IMAGE)
	$(TESTS_DIR)/qemu_ahci_fs_test.sh $(OS_IMAGE)
	$(TESTS_DIR)/qemu_fork_test.sh $(OS_IMAGE)
	$(TESTS_DIR)/qemu_cow_test.sh $(OS_IMAGE)
	$(TESTS_DIR)/qemu_zones_test.sh $(OS_IMAGE)
	$(TESTS_DIR)/qemu_zpersist_test.sh $(OS_IMAGE)
	$(TESTS_DIR)/qemu_zquota_test.sh $(OS_IMAGE)
	$(TESTS_DIR)/qemu_smf01_test.sh $(OS_IMAGE)
	$(TESTS_DIR)/qemu_zonasvc01_test.sh $(OS_IMAGE)
	$(TESTS_DIR)/qemu_zoneip_test.sh $(OS_IMAGE)
	$(TESTS_DIR)/qemu_zonanet01_test.sh $(OS_IMAGE)
	$(TESTS_DIR)/qemu_sched_test.sh $(OS_IMAGE)
	$(TESTS_DIR)/qemu_shellpreempt_test.sh $(OS_IMAGE)
	$(TESTS_DIR)/qemu_red04_test.sh $(OS_IMAGE)
	$(TESTS_DIR)/qemu_obs02_test.sh $(OS_IMAGE)
	$(TESTS_DIR)/qemu_red05_test.sh $(OS_IMAGE)
	$(MAKE) qemu-apic01-test
	$(MAKE) qemu-memsec01-test
	$(MAKE) qemu-acpi01-test
	$(MAKE) uefi-pe-test
	@if [ -n "$(OVMF_CODE)$(OVMF_BIOS)" ]; then $(MAKE) qemu-uefi-test qemu-uefi-blk-test; \
	  else echo "SKIP qemu-uefi-test, qemu-uefi-blk-test: no hay firmware UEFI (OVMF_CODE/OVMF_BIOS); el kernel NO se arrancó por UEFI"; fi
	$(TESTS_DIR)/qemu_cpu_test.sh $(OS_IMAGE)
	$(TESTS_DIR)/qemu_cpu_test.sh $(OS_IMAGE) "-icount shift=4"
	COPIHUE=$(abspath $(COPIHUE)) $(TESTS_DIR)/stage2_big_test.sh $(BUILD_DIR)
	COPIHUE=$(abspath $(COPIHUE)) $(TESTS_DIR)/qemu_bigkernel_test.sh $(BUILD_DIR) $(KERNEL_IMAGE_MIB)

# BOOT-02: solo el kernel grande (BIOS y UEFI) y los bordes de la etapa 2.
.PHONY: qemu-bigkernel-test stage2-big-test
qemu-bigkernel-test: $(KERNEL)
	COPIHUE=$(abspath $(COPIHUE)) $(TESTS_DIR)/qemu_bigkernel_test.sh $(BUILD_DIR) $(KERNEL_IMAGE_MIB)
stage2-big-test: $(OS_IMAGE)
	COPIHUE=$(abspath $(COPIHUE)) $(TESTS_DIR)/stage2_big_test.sh $(BUILD_DIR)

# Solo el arranque y las demos (tests/qemu_shell_test.sh): nx, hh, user, sched,
# disco, fs, exec, zonas, red de usuario y trazas. Reescribe el disco de datos.
qemu-shell-test: $(OS_IMAGE)
	dd if=/dev/zero of=$(DATA_IMG) bs=512 count=$(DATA_SECTORS) status=none
	$(TESTS_DIR)/qemu_shell_test.sh $(OS_IMAGE)

# Solo la red por IRQ y UDP. Usa una copia nueva del disco de datos.
qemu-udp-test: $(OS_IMAGE)
	$(TESTS_DIR)/qemu_udp_test.sh $(OS_IMAGE)

# VM-01: NULL en anillo 0 sin sonda detiene el kernel con diagnóstico (tests/qemu_vm_test.sh).
qemu-vm-test: $(OS_IMAGE) $(DATA_IMG)
	$(TESTS_DIR)/qemu_vm_test.sh $(OS_IMAGE)

# HR-01: lectura de sectores por AHCI (tests/qemu_ahci_test.sh). Arranca por
# BIOS+IDE como siempre y cuelga un controlador AHCI con un disco SATA.
qemu-ahci-test: $(OS_IMAGE)
	$(TESTS_DIR)/qemu_ahci_test.sh $(OS_IMAGE)

# HR-03: disk y fs sobre el disco SATA por blk (tests/qemu_ahci_fs_test.sh).
qemu-ahci-fs-test: $(OS_IMAGE)
	$(TESTS_DIR)/qemu_ahci_fs_test.sh $(OS_IMAGE)

# ZONAS-IP: una IP por zona y zonas en segundo plano (tests/qemu_zoneip_test.sh).
.PHONY: qemu-zoneip-test
qemu-zoneip-test: $(OS_IMAGE)
	$(TESTS_DIR)/qemu_zoneip_test.sh $(OS_IMAGE)

# ZONA-PERSIST-01: manifiestos guardados en /etc/zonas, tres arranques sobre el
# mismo disco (tests/qemu_zpersist_test.sh).
.PHONY: qemu-zpersist-test
qemu-zpersist-test: $(OS_IMAGE)
	$(TESTS_DIR)/qemu_zpersist_test.sh $(OS_IMAGE)

# ZONA-QUOTA-01: cuota de bloques en disco por zona (`zone dquota`), dos
# arranques sobre el mismo disco (tests/qemu_zquota_test.sh).
.PHONY: qemu-zquota-test
qemu-zquota-test: $(OS_IMAGE)
	$(TESTS_DIR)/qemu_zquota_test.sh $(OS_IMAGE)

# ZONA-NET-01: IP exclusiva por zona con `zone ip` y aislamiento de la red por
# zona, dos arranques sobre el mismo disco (tests/qemu_zonanet01_test.sh).
.PHONY: qemu-zonanet01-test
qemu-zonanet01-test: $(OS_IMAGE)
	$(TESTS_DIR)/qemu_zonanet01_test.sh $(OS_IMAGE)
# SMF-01: supervisión y reinicio automático de zonas (`zone policy`, `zone
# clear`, `zone stat`), dos arranques sobre el mismo disco
# (tests/qemu_smf01_test.sh).
.PHONY: qemu-smf01-test
qemu-smf01-test: $(OS_IMAGE)
	$(TESTS_DIR)/qemu_smf01_test.sh $(OS_IMAGE)

# ZONA-SVC-01: varios servicios (programas) por zona con manifiesto (`zone svc
# add|del|list`, service=), dos arranques sobre el mismo disco
# (tests/qemu_zonasvc01_test.sh).
.PHONY: qemu-zonasvc01-test
qemu-zonasvc01-test: $(OS_IMAGE)
	$(TESTS_DIR)/qemu_zonasvc01_test.sh $(OS_IMAGE)

# APIC-01: Local APIC, timer del LAPIC calibrado contra el PIT y el comando
# `apic`, por BIOS y por UEFI (tests/qemu_apic01_test.sh). Sin OVMF falla.
.PHONY: qemu-apic01-test
qemu-apic01-test: $(OS_IMAGE) $(UEFI_EFI) $(UEFI_KERNEL)
	$(TESTS_DIR)/qemu_apic01_test.sh $(OS_IMAGE) $(UEFI_ESP)

# MEM-SEC-01: EFER.NXE, CR0.WP, W^X estricto, guardas de pila, clasificación del
# #PF y `memsec`, por BIOS y por UEFI (tests/qemu_memsec01_test.sh). Sin OVMF falla.
.PHONY: qemu-memsec01-test
qemu-memsec01-test: $(OS_IMAGE) $(UEFI_EFI) $(UEFI_KERNEL)
	$(TESTS_DIR)/qemu_memsec01_test.sh $(OS_IMAGE) $(UEFI_ESP)
# ACPI-01: RSDP (EBDA/ROM por BIOS, ConfigurationTable por UEFI vía bootinfo),
# RSDT/XSDT y MADT, el comando `acpi` y los casos de error de `acpitest`, por
# BIOS con -smp 1 y -smp 2 y por UEFI con -smp 2 (tests/qemu_acpi01_test.sh).
# Sin OVMF falla.
.PHONY: qemu-acpi01-test
qemu-acpi01-test: $(OS_IMAGE) $(UEFI_EFI) $(UEFI_KERNEL)
	$(TESTS_DIR)/qemu_acpi01_test.sh $(OS_IMAGE) $(UEFI_ESP)

# SCHED: planificador apropiativo, N ranuras y wait bloqueante (tests/qemu_sched_test.sh).
.PHONY: qemu-sched-test
qemu-sched-test: $(OS_IMAGE)
	$(TESTS_DIR)/qemu_sched_test.sh $(OS_IMAGE)

# SHELL-PREEMPT: el shell apropiable en comandos normales y los candados
# (tests/qemu_shellpreempt_test.sh).
.PHONY: qemu-shellpreempt-test
qemu-shellpreempt-test: $(OS_IMAGE)
	$(TESTS_DIR)/qemu_shellpreempt_test.sh $(OS_IMAGE)

# RED-04: el candado durmiente LK_NET y los comandos de red con zonas en
# segundo plano (tests/qemu_red04_test.sh).
.PHONY: qemu-red04-test
qemu-red04-test: $(OS_IMAGE)
	$(TESTS_DIR)/qemu_red04_test.sh $(OS_IMAGE)

# RED-05: sockets heredados en fork con conteo de referencias: servidor
# accept + fork, UDP compartido, ciclos sin fugas, tope y zonas
# (tests/qemu_red05_test.sh).
.PHONY: qemu-red05-test
qemu-red05-test: $(OS_IMAGE)
	$(TESTS_DIR)/qemu_red05_test.sh $(OS_IMAGE)

# Etapa 4: fork, wait y exec desde anillo 3 (tests/qemu_fork_test.sh).
.PHONY: qemu-fork-test
qemu-fork-test: $(OS_IMAGE)
	$(TESTS_DIR)/qemu_fork_test.sh $(OS_IMAGE)

# COW-01: solo la copia en escritura de fork (tests/qemu_cow_test.sh).
.PHONY: qemu-cow-test
qemu-cow-test: $(OS_IMAGE) $(DATA_IMG)
	$(TESTS_DIR)/qemu_cow_test.sh $(OS_IMAGE)

# Solo scripts/mkaxe.sh (EX-02): cabeceras AXE1 y AXE2, relleno, bss y rechazos.
# No arranca QEMU.
mkaxe-test:
	$(TESTS_DIR)/mkaxe_test.sh

# EX-09: comprueba que el compilador emite el store de f(x)[0] = v / *f(x) = v y rechaza f(x) = v.
.PHONY: copihue-gaps-test
copihue-gaps-test: $(COPIHUE)
	sh $(TESTS_DIR)/copihue_gaps_test.sh $(abspath $(COPIHUE))

# Solo AXE2 de mkaxe.sh (EX-02) y ataques de anillo 3 contra un AXE2. Usa
# copias nuevas de imagen y disco.
qemu-axe2-test: $(OS_IMAGE)
	$(TESTS_DIR)/qemu_axe2_test.sh $(OS_IMAGE)

# Solo ataques de anillo 3 contra un AXE1 (los de qemu_shell_test.sh, aparte y
# con QEMU_EXTRA). Usa copias nuevas de imagen y disco.
qemu-atk1-test: $(OS_IMAGE)
	$(TESTS_DIR)/qemu_atk1_test.sh $(OS_IMAGE)

# EX-03/EX-04: estabilidad de las baterías de ataques AXE2 y AXE1 y de la
# retransmisión rápida de TCP (tests/qemu_fast_test.sh). STAB_N corridas de
# cada una (6 por defecto), STAB_PAR a la vez, con -icount shift=7 y sin icount.
# Deja los registros en build/stab/ y falla si alguna corrida falla.
STAB_N   ?= 6
STAB_PAR ?= 3
STAB_TESTS ?= axe2 atk1 fast burst
STAB_DIR  = $(BUILD_DIR)/stab
qemu-stab-test: $(OS_IMAGE)
	rm -rf $(STAB_DIR) && mkdir -p $(STAB_DIR)
	@set -e; for t in $(STAB_TESTS); do \
	  echo "--- $$t, -icount shift=7"; \
	  bash $(TESTS_DIR)/repeat.sh $(STAB_DIR)/$${t}_icount $(STAB_N) $(STAB_PAR) $(TESTS_DIR)/qemu_$${t}_test.sh $(OS_IMAGE) || rc=1; \
	  echo "--- $$t, sin icount"; \
	  bash $(TESTS_DIR)/repeat.sh $(STAB_DIR)/$${t}_sin $(STAB_N) $(STAB_PAR) $(TESTS_DIR)/qemu_$${t}_test.sh $(OS_IMAGE) sin-icount || rc=1; \
	done; exit $${rc:-0}

# Solo programas de varias páginas (EX-01). Usa copias nuevas de imagen y disco.
qemu-big-test: $(OS_IMAGE)
	$(TESTS_DIR)/qemu_big_test.sh $(OS_IMAGE)

# Solo TCP (RD-02). Usa una copia nueva del disco de datos.
qemu-tcp-test: $(OS_IMAGE)
	$(TESTS_DIR)/qemu_tcp_test.sh $(OS_IMAGE)

# Solo el servidor HTTP/1.0 de anillo 3 (WEB). Disco de datos propio.
qemu-http-test: $(OS_IMAGE)
	$(TESTS_DIR)/qemu_http_test.sh $(OS_IMAGE)

# HTTP-02: /www, /zonas y /fs en httpd (tests/qemu_http02_test.sh). Disco propio.
qemu-http02-test: $(OS_IMAGE)
	$(TESTS_DIR)/qemu_http02_test.sh $(OS_IMAGE)

# HTTP-03: httpd concurrente con accept() + fork() (tests/qemu_http03_test.sh).
# Disco propio.
qemu-http03-test: $(OS_IMAGE)
	$(TESTS_DIR)/qemu_http03_test.sh $(OS_IMAGE)

# EX-04: retransmisión rápida con pérdida real. Usa copias nuevas de imagen y
# disco; QEMU_EXTRA="-icount shift=7" suma opciones a QEMU.
qemu-fast-test: $(OS_IMAGE)
	$(TESTS_DIR)/qemu_fast_test.sh $(OS_IMAGE)

# EX-05: pérdida de varios segmentos dentro de una ráfaga (par, separados,
# tanda de 4 y cola) con tcpsnd. Mismas opciones que la anterior.
qemu-burst-test: $(OS_IMAGE)
	$(TESTS_DIR)/qemu_burst_test.sh $(OS_IMAGE)

# Solo trazas (OB-01). Usa una copia nueva del disco de datos.
qemu-trace-test: $(OS_IMAGE)
	$(TESTS_DIR)/qemu_trace_test.sh $(OS_IMAGE)

# Solo el trazador de DTRACE-01: maestro, filtros antes de grabar, desborde,
# zone-state, switch y negación por zona. Copias nuevas de imagen y disco.
qemu-dtrace-test: $(OS_IMAGE)
	$(TESTS_DIR)/qemu_dtrace_test.sh $(OS_IMAGE)

# Solo DTRACE-02: agregaciones en vivo (trace agg, hist, clear; filtros y
# maestro; ops 9 y 10 de la syscall 23, -70 desde una zona) y la ráfaga de
# entrada por el teclado PS/2 sin caracteres perdidos. Copias nuevas de imagen
# y disco.
qemu-dtrace2-test: $(OS_IMAGE)
	$(TESTS_DIR)/qemu_dtrace2_test.sh $(OS_IMAGE)

# Solo el cambio de zona en switch_to (OB-02). Usa una copia nueva del disco.
qemu-zswitch-test: $(OS_IMAGE)
	$(TESTS_DIR)/qemu_zswitch_test.sh $(OS_IMAGE)

# Solo el aislamiento entre zonas (OB-02, etapa 7). Usa una copia nueva del disco.
qemu-iso-test: $(OS_IMAGE)
	$(TESTS_DIR)/qemu_iso_test.sh $(OS_IMAGE)

# Solo FS-02: directorios, archivos grandes, scrub, raíz por zona y
# zone destroy. Usa una copia nueva del disco de datos.
qemu-fs2-test: $(OS_IMAGE)
	$(TESTS_DIR)/qemu_fs2_test.sh $(OS_IMAGE)

# Solo FS-03: fs migrate (discos v1 armados con scripts/mkv1.c), fs snap rm y
# fs rm -r. Usa copias nuevas de la imagen y del disco de datos. Con
# V1_KERNEL_IMG=ruta suma la sección del kernel v1 real (ver la prueba).
qemu-fs3-test: $(OS_IMAGE)
	$(TESTS_DIR)/qemu_fs3_test.sh $(OS_IMAGE)

# Solo FS-03 (diff, snap del, stat): fs diff entre snapshots y contra el vivo,
# fs snap del con las cuentas de fs stat, uso por zona y códigos distintos.
qemu-fs03-test: $(OS_IMAGE)
	$(TESTS_DIR)/qemu_fs03_test.sh $(OS_IMAGE)

# FS-04 (cp, mv, rm -r): fs cp de archivos chicos y con indirecto, fs mv
# atómico (un solo commit) entre directorios, fs rm -r con un snapshot
# encima, cuota de zona y un código por causa. Usa copias nuevas de la
# imagen y del disco de datos.
.PHONY: qemu-fs04-test
qemu-fs04-test: $(OS_IMAGE)
	$(TESTS_DIR)/qemu_fs04_test.sh $(OS_IMAGE)

# FS-05 (send, recv): fs send de un snapshot a un flujo LFS5 con CRC32 de punta
# a punta y fs recv a un snapshot nuevo en un solo commit; corrupción, flujos
# truncados y malformados, un código por causa, y dos arranques. Usa copias
# nuevas de la imagen y del disco de datos.
.PHONY: qemu-fs05-test
qemu-fs05-test: $(OS_IMAGE)
	$(TESTS_DIR)/qemu_fs05_test.sh $(OS_IMAGE)

# FS-06 (send -i, recv incremental): solo las diferencias entre dos snapshots
# (+, M, -, T) con el nombre y la huella de la base; recv valida todo y aplica
# sobre una copia COW de la base en un solo commit; corrupción, truncado, base
# inexistente o con otra huella, un código por causa, y dos arranques. Usa
# copias nuevas de la imagen y del disco de datos.
.PHONY: qemu-fs06-test
qemu-fs06-test: $(OS_IMAGE)
	$(TESTS_DIR)/qemu_fs06_test.sh $(OS_IMAGE)

# OBS-02: historial del shell (history, history clear, flechas arriba/abajo por
# sendkey) y top (resumen, zonas y procesos), también con una zona en segundo
# plano. Usa copias nuevas de la imagen y del disco de datos.
.PHONY: qemu-obs02-test
qemu-obs02-test: $(OS_IMAGE)
	$(TESTS_DIR)/qemu_obs02_test.sh $(OS_IMAGE)

# Solo FS-04/1: 6 corridas de la prueba de aislamiento con -icount shift=4,
# a la vez, sin timeout ATA ("exec fail 1").
qemu-ata-test: $(OS_IMAGE)
	$(TESTS_DIR)/qemu_ata_test.sh $(OS_IMAGE)

# Solo FS-04/3: cuota de CPU por zona (zone cpu), con el reloj normal y con
# -icount shift=4.
qemu-cpu-test: $(OS_IMAGE)
	$(TESTS_DIR)/qemu_cpu_test.sh $(OS_IMAGE)
	$(TESTS_DIR)/qemu_cpu_test.sh $(OS_IMAGE) "-icount shift=4"

# La imagen es un binario plano: gdb no tiene tabla de símbolos ELF.
debug: $(OS_IMAGE) $(DATA_IMG)
	qemu-system-$(ARCH) $(QEMU_CPU) $(QEMU_DRIVES) -display curses -s -S

clean:
	rm -rf $(BUILD_DIR)
	rm -f $(USER_IMGS) $(KERNEL_SRC)/copihue/*_img.lap

help:
	@echo "LapageriaOS $(VERSION) — kernel y arranque en Copihue $(COPIHUE_COMMIT)"
	@echo ""
	@echo "  make all        Imagen de arranque en build/lapageriaos.img"
	@echo "                  (copihue --boot, --flat; la primera vez compila Copihue)."
	@echo "  make qemu       Arranca la imagen en QEMU (curses, teclado PS/2)."
	@echo "                  Agrega build/data.img como IDE esclavo (index=1)."
	@echo "  make qemu-test  Arranque mudo: sendkey y comprobaciones por COM1."
	@echo "                  Incluye el disco de datos (ata, bloques, CRC, fs, exec)"
	@echo "                  la red de usuario con e1000 (arp, ping, descarte)"
	@echo "                  y trace (sondas, anillo, perdidos)."
	@echo "                  Y la red por IRQ con UDP (eco con socat y hostfwd, zonas,"
	@echo "                  recv bloqueante, dos procesos, ráfaga, ICMP unreachable)."
	@echo "  make qemu-udp-test  Solo esa prueba de red (tests/qemu_udp_test.sh)."
	@echo "  make qemu-big-test  Solo programas de varias páginas, AXE2 (tests/qemu_big_test.sh)."
	@echo "  make mkaxe-test  Solo scripts/mkaxe.sh en el anfitrión (tests/mkaxe_test.sh)."
	@echo "  make qemu-axe2-test  Solo AXE2 del compilador y ataques de anillo 3 (tests/qemu_axe2_test.sh)."
	@echo "  make qemu-atk1-test  Solo ataques de anillo 3 contra un AXE1 (tests/qemu_atk1_test.sh)."
	@echo "  make qemu-fast-test  Solo la retransmisión rápida de TCP con pérdida real (tests/qemu_fast_test.sh)."
	@echo "  make qemu-burst-test  Solo la pérdida de varios segmentos en una ráfaga de TCP (tests/qemu_burst_test.sh)."
	@echo "  make qemu-shell-test  Solo el arranque, las demos (con guarda) y el shell (tests/qemu_shell_test.sh)."
	@echo "  make qemu-stab-test  6 corridas de las baterías AXE2 y AXE1, de la retransmisión rápida y de la pérdida en ráfaga, con y sin -icount shift=7."
	@echo "  make qemu-tcp-test  Solo la prueba de TCP (tests/qemu_tcp_test.sh)."
	@echo "  make qemu-http-test  Solo el servidor HTTP/1.0 de anillo 3 (tests/qemu_http_test.sh)."
	@echo "  make qemu-http02-test  Solo /www, /zonas y /fs de httpd (tests/qemu_http02_test.sh, HTTP-02)."
	@echo "  make qemu-http03-test  Solo httpd concurrente con accept() + fork() (tests/qemu_http03_test.sh, HTTP-03)."
	@echo "  make qemu-trace-test  Solo la prueba de trazas (tests/qemu_trace_test.sh)."
	@echo "  make qemu-dtrace-test  Solo el trazador con filtros, maestro y negación por zona (tests/qemu_dtrace_test.sh)."
	@echo "  make qemu-cow-test  Solo la copia en escritura de fork: refcount, cuota de zona y sin fugas (tests/qemu_cow_test.sh)."
	@echo "  make qemu-dtrace2-test  Solo las agregaciones en vivo y la ráfaga de teclado sin pérdidas (tests/qemu_dtrace2_test.sh)."
	@echo "  make qemu-zswitch-test  Solo el cambio de zona en switch_to (tests/qemu_zswitch_test.sh)."
	@echo "  make qemu-iso-test  Solo el aislamiento entre zonas (tests/qemu_iso_test.sh)."
	@echo "  make qemu-zoneip-test  Solo la IP por zona y las zonas en segundo plano (tests/qemu_zoneip_test.sh)."
	@echo "  make qemu-zpersist-test  Solo los manifiestos guardados en /etc/zonas entre reinicios (tests/qemu_zpersist_test.sh)."
	@echo "  make qemu-zquota-test  Solo la cuota de disco por zona (zone dquota), con reinicio (tests/qemu_zquota_test.sh)."
	@echo "  make qemu-zonanet01-test  Solo la IP exclusiva por zona (zone ip) y el aislamiento de red, con reinicio (tests/qemu_zonanet01_test.sh)."
	@echo "  make qemu-smf01-test  Solo la supervisión y el reinicio automático de zonas (SMF-01), con reinicio (tests/qemu_smf01_test.sh)."
	@echo "  make qemu-zonasvc01-test  Solo los manifiestos multiprograma por zona (zone svc, service=), con reinicio (tests/qemu_zonasvc01_test.sh)."
	@echo "  make qemu-apic01-test  Solo el Local APIC, el timer del LAPIC calibrado y apic, BIOS y UEFI (tests/qemu_apic01_test.sh)."
	@echo "  make qemu-acpi01-test  Solo el parser ACPI (RSDP, RSDT/XSDT, MADT), acpi y acpitest, BIOS -smp 1/2 y UEFI -smp 2 (tests/qemu_acpi01_test.sh)."
	@echo "  make qemu-sched-test   Solo el planificador apropiativo, las N ranuras y wait bloqueante (tests/qemu_sched_test.sh)."
	@echo "  make qemu-shellpreempt-test  Solo el shell apropiable en comandos y los candados (tests/qemu_shellpreempt_test.sh)."
	@echo "  make qemu-red04-test  Solo el candado LK_NET y los comandos de red con zonas en segundo plano (tests/qemu_red04_test.sh)."
	@echo "  make qemu-red05-test  Solo los sockets heredados en fork con conteo de referencias (tests/qemu_red05_test.sh)."
	@echo "  make qemu-fs2-test  Solo directorios, archivos grandes, scrub y raíz por zona (tests/qemu_fs2_test.sh)."
	@echo "  make qemu-fs3-test  Solo fs migrate, fs snap rm y fs rm -r (tests/qemu_fs3_test.sh)."
	@echo "  make qemu-fs03-test  Solo fs diff, fs snap del y fs stat sin ruta (tests/qemu_fs03_test.sh)."
	@echo "  make qemu-fs04-test  Solo fs cp, fs mv atómico y fs rm -r con snapshots (tests/qemu_fs04_test.sh)."
	@echo "  make qemu-fs05-test  Solo fs send y fs recv de snapshots con CRC32, con reinicio (tests/qemu_fs05_test.sh)."
	@echo "  make qemu-fs06-test  Solo fs send -i y fs recv incremental (COW sobre la base, huella), con reinicio (tests/qemu_fs06_test.sh)."
	@echo "  make qemu-ata-test  Solo el timeout ATA con -icount shift=4 (tests/qemu_ata_test.sh)."
	@echo "  make qemu-cpu-test  Solo la cuota de CPU por zona (tests/qemu_cpu_test.sh)."
	@echo "  make qemu-bigkernel-test  Solo el kernel grande con relleno, BIOS y UEFI (tests/qemu_bigkernel_test.sh)."
	@echo "  make stage2-big-test  Solo la carga hasta el tope y los bordes del marcador (tests/stage2_big_test.sh)."
	@echo "  make debug      Igual que qemu, esperando gdb en tcp::1234."
	@echo "  make clean      Borra build/."
	@echo "  make help       Esta lista."
	@echo ""
	@echo "La etapa 2 pide ceil(tamaño de kernel.bin / 512) sectores (tope $(KERNEL_MAX_SECTORS), región de $(KERNEL_IMAGE_MIB) MiB)."
	@echo "Compilador local: make COPIHUE=/ruta/al/copihue all"
