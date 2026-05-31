#!/bin/bash -e

export PATH=$PATH:/usr/local/go/bin:/bin:/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin

# ---------------------------------------------------------------------------
# qemu-user deadlock guard for Go builds.
#
# stage3 is built in an aarch64/armhf chroot that runs on an x86 host via
# qemu-binfmt (user-mode emulation). Since Go 1.14 the runtime preempts
# goroutines with signals (SIGURG); qemu-user mishandles that signal delivery
# and the `go build` of bettercap/pwngrid deadlocks (0% CPU, hangs forever).
# This is intermittent/timing-dependent, so a build can look fine one run and
# hang the next. Disabling async preemption makes Go builds reliable under qemu.
# GOMAXPROCS=1 further avoids multi-P preemption races for the same reason.
export GODEBUG=asyncpreemptoff=1
export GOMAXPROCS=1
export GOFLAGS=-p=1

# install go packages
for pkg in bettercap pwngrid; do
    if [ -d "/home/pi/"/$pkg ] ; then
        echo -e "\e[32m===> Installing $pkg ===\e[0m"
        if [ $pkg = "pwngrid" ]; then
            cd "/home/pi/pwngrid"
            git pull
            go mod tidy
            make
            make install
        elif [ $pkg = "bettercap" ]; then
            cd "/home/pi/bettercap"
            git pull
            go mod tidy
            make
            make install
        fi
    else
        echo -e "\e[32m===> Installing $pkg ===\e[0m"
        if [ $pkg = "pwngrid" ]; then
            cd "/home/pi"
            git clone https://github.com/jayofelony/pwngrid.git
            cd "/home/pi/pwngrid"
            go mod tidy
            make
            make install
        elif [ $pkg = "bettercap" ]; then
            cd "/home/pi"
            git clone --recurse-submodules https://github.com/bettercap/bettercap.git
            cd "/home/pi/bettercap"
            go mod tidy
            make
            make install
        fi
    fi
done
# install bettercap caplets
echo -e "\e[32m=== Installing bettercap caplets ===\e[0m"
cd "/home/pi/"
git clone https://github.com/jayofelony/caplets.git
cd "/home/pi/caplets"
make install
rm -rf "/home/pi/caplets"