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

# Pin pi-gen to the last *Bookworm* tags. nexmon (brcmfmac-nexmon-dkms 6.12.2,
# stage3/04-nexmon) only builds against the Linux 6.12 kernel that Bookworm ships.
# pi-gen master now defaults to Trixie (kernel 6.18+), which nexmon cannot compile
# against, so do NOT track the latest pi-gen. Bump these only to another bookworm tag.
PIGEN_TAG_32 ?= 2025-11-24-raspios-bookworm-armhf
PIGEN_TAG_64 ?= 2025-11-24-raspios-bookworm-arm64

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

# clone pi-gen into pi-gen-64bit folder (pinned to a bookworm tag, see above)
64bit:
	[ -d pi-gen-64bit ] || git clone "https://github.com/RPi-Distro/pi-gen.git" pi-gen-64bit
	cd pi-gen-64bit && git fetch --tags --force && git checkout -f $(PIGEN_TAG_64)
	rm -rf pi-gen-64bit/stage2/EXPORT_IMAGE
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
