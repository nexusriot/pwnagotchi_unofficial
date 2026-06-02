# Set an absolute path in the config file for WORK_DIR and DEPLOY_DIR
# DEPLOY_DIR is where the final image will be stored
# WORK_DIR is where all the data is stored before merged into an image
# WORK_DIR can use up to 20GB of storage space
# refer to https://github.com/RPi-Distro/pi-gen/blob/master/README.md
# sudo apt-get install -y make git quilt qemu-user-static debootstrap zerofree libarchive-tools curl pigz arch-test qemu-utils qemu-system-arm qemu-user
# gcc-aarch64-linux-gnu gcc-arm-linux-gnueabihf

BUILD_USER ?= $(shell whoami)
BUILD_HOME ?= $(shell eval echo ~$(BUILD_USER))
IMAGE_DIR ?= $(BUILD_HOME)/images

# nexmon (brcmfmac-nexmon-dkms 6.12.2, stage3/04-nexmon) only builds against the
# Linux *6.12* series. The kernel must therefore stay on 6.12 no matter the distro.
#
#   32-bit  -> Raspberry Pi OS *Bookworm* tag. Bookworm's rpi repo still ships a
#              6.12 kernel (linux-image-rpi-v7l), so nexmon builds normally.
#              Bump only to another bookworm tag.
#
#   64-bit  -> Raspberry Pi OS *Trixie* tag, BUT the rpi Trixie repo no longer
#              offers a 6.12 kernel (it floated to linux-image-rpi-v8 6.18.x, which
#              nexmon cannot compile). So for 64-bit we swap the rpi kernel for
#              Debian's generic arm64 kernel, which on Trixie is 6.12 (Debian 13
#              LTS). linux-image-arm64 + raspi-firmware is exactly the combo
#              Debian's own Raspberry Pi images use, so it boots and brcmfmac WiFi
#              works; the nexmon 6.12 DKMS then builds against its 6.12 headers.
#              See the kernel-package swap in the 64bit target below.
PIGEN_TAG_32 ?= 2025-11-24-raspios-bookworm-armhf
PIGEN_TAG_64 ?= 2026-04-13-raspios-trixie-arm64

# clone pi-gen into pi-gen-32bit folder
32bit:
	[ -d pi-gen-32bit ] || git clone "https://github.com/RPi-Distro/pi-gen.git" pi-gen-32bit
	cd pi-gen-32bit && git fetch --tags --force && git checkout -f $(PIGEN_TAG_32)
	rm -rf pi-gen-32bit/stage2/EXPORT_IMAGE
	sed -i "s|WORK_DIR=.*|WORK_DIR=\"$(BUILD_HOME)/work-32bit\"|" config-32bit
	sed -i "s|DEPLOY_DIR=.*|DEPLOY_DIR=\"$(IMAGE_DIR)\"|" config-32bit
	sudo ./pi-gen-32bit/build.sh -c config-32bit
	mkdir -p $(IMAGE_DIR)
	sudo chown $(BUILD_USER):$(BUILD_USER) -R $(IMAGE_DIR)

# clone pi-gen into pi-gen-64bit folder (Trixie tag + Debian 6.12 kernel, see above)
64bit:
	[ -d pi-gen-64bit ] || git clone "https://github.com/RPi-Distro/pi-gen.git" pi-gen-64bit
	cd pi-gen-64bit && git fetch --tags --force && git checkout -f $(PIGEN_TAG_64)
	rm -rf pi-gen-64bit/stage2/EXPORT_IMAGE
	# Swap the Raspberry Pi kernel (6.18 on Trixie, breaks nexmon) for Debian's
	# generic arm64 kernel (6.12 on Trixie). Done here, after checkout -f, because
	# pi-gen resets its own tree every build. raspi-firmware stages it to /boot/firmware.
	printf 'initramfs-tools\nraspi-firmware\nlinux-image-arm64\nlinux-headers-arm64\n' > pi-gen-64bit/stage0/02-firmware/01-packages
	sed -i "s|WORK_DIR=.*|WORK_DIR=\"$(BUILD_HOME)/work-64bit\"|" config-64bit
	sed -i "s|DEPLOY_DIR=.*|DEPLOY_DIR=\"$(IMAGE_DIR)\"|" config-64bit
	sudo ./pi-gen-64bit/build.sh -c config-64bit
	mkdir -p $(IMAGE_DIR)
	sudo chown $(BUILD_USER):$(BUILD_USER) -R $(IMAGE_DIR)

update_langs:
	@for lang in pwnagotchi/locale/*/; do\
		echo "updating language: $$lang ..."; \
		./scripts/language.sh update $$(basename $$lang); \
	done

compile_langs:
	@for lang in pwnagotchi/locale/*/; do\
		echo "compiling language: $$lang ..."; \
		./scripts/language.sh compile $$(basename $$lang); \
	done
