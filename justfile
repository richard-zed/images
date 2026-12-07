_default: help
	@just --list

# Important information.
help:
	# This justfile creates a Containerfile, and builds and runs 2 images.
	# moss:minimal and moss:chroot
	# Both contain only moss and ca-certificates and their dependencies.
	#
	# moss:minimal uses / as it's rootfs.
	# This is likely what you should use, unless you're having problems.
	# EXDEV, EPERM, EBUSY are some errors you may see.
	# In which case, moss:chroot is what you should use.
	# 
	# moss:chroot uses alpine as it's rootfs, and moss:minimal is in /rootfs.
	# It chroot's into /rootfs as the entrypoint.
	# The problem is /rootfs needs to be backed by a real disk location on the host system.
	# It needs the env var CHROOT_DIR set because of that.
	# CHROOT_DIR=/opt/moss just chroot
	# Use that or export to set it before using just chroot.
	# moss:chroot will also have persistence because of that.
	# Use `just clean` to clear CHROOT_DIR for rebuilds.

# Creates the Containerfile.
build:
	#!/usr/bin/bash
	cat > ./Containerfile <<-'This is the end.'
	# Stage: builder
	FROM alpine:3.25 AS builder
	ENV PATH=/root/.local/bin:/root/.cargo/bin:$PATH
	ENV MOSS_FSTREE_NATIVE_STRATEGY=hardlink
	RUN apk add --no-cache bash build-base ca-certificates clang make curl git openssl-dev pkgconf protobuf-dev just cargo
	RUN git clone https://github.com/aerynos/os-tools.git && cd os-tools && just get-started && mkdir /build
	RUN moss --directory /build repo add unstable https://cdn.aerynos.dev --root-index channel=main,version=stream/unstable --priority 0
	RUN moss --directory /build repo update
	RUN --security=insecure moss --directory /build --yes pkg add moss ca-certificates
	# Stage: exporter
	FROM scratch AS exporter
	ENV MOSS_FSTREE_NATIVE_STRATEGY=hardlink
	COPY --from=builder /build /
	# Stage: chrooter
	FROM alpine:3.25 AS chrooter
	ENV MOSS_FSTREE_NATIVE_STRATEGY=hardlink
	COPY --from=builder /build /rootfs
	ENTRYPOINT ["chroot", "/rootfs"]
	CMD ["bash"]
	This is the end.

# Builds the moss:minimal image.
build-minimal: build
	docker build --load --rm --builder insecure --allow security.insecure \
		--file ./Containerfile --target exporter \
		--tag moss:minimal .

# Builds the moss:chroot image and copies to $CHROOT_DIR.
build-chroot: build
	docker build --load --rm --builder insecure --allow security.insecure \
		--file ./Containerfile --target chrooter \
		--tag moss:chroot .
	docker run --rm \
		--entrypoint "" \
		--volume {{ quote(env('CHROOT_DIR')) }}:/output \
		moss:chroot \
		sh -c 'cp -a /rootfs/. /output'

# Runs moss:minimal.
run-minimal: 
	docker run --rm --interactive --tty \
		moss:minimal bash

# Runs moss:chroot.
run-chroot:
	docker run --rm --interactive --tty \
		--volume /dev:/rootfs/dev \
		--volume /proc:/rootfs/proc \
		--volume /sys:/rootfs/sys:ro \
		--volume /etc/resolv.conf:/rootfs/etc/resolv.conf:ro \
		--volume {{ quote(env('CHROOT_DIR')) }}:/rootfs \
		moss:chroot bash

# Runs moss:chroot with an overlay.
run-chroot-ephmeral:
	docker volume create --driver local --opt type=overlay \
		--opt o=lowerdir={{ quote(env('CHROOT_DIR')) }},upperdir={{ quote(env('CHROOT_OVERLAY_DIR'))}},workdir=/tmp/chroot-work \
		--opt device=overlay ephmeral
	docker run --rm --interactive --tty \
		--volume /dev:/rootfs/dev \
		--volume /proc:/rootfs/proc \
		--volume /sys:/rootfs/sys:ro \
		--volume /etc/resolv.conf:/rootfs/etc/resolv.conf:ro \
		--volume ephmeral:/rootfs \
		moss:chroot bash
	docker volume rm ephmeral

# Runs build, build-minimal, then run-minimal.
minimal: build-minimal run-minimal

# Runs build, build-chroot, then run-chroot.
chroot: build-chroot run-chroot

# Removes all files in $CHROOT_DIR. *CHROOT NEEDS TO BE REBUILT AFTER THIS!*
clean:                                                                                                                                                
	docker run --rm \
		--entrypoint "" \
		--volume {{ quote(env('CHROOT_DIR')) }}:/output \
		moss:chroot \
		find /output -mindepth 1 -maxdepth 1 -exec rm -rf -- {} +
