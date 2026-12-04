FROM registry.fedoraproject.org/fedora:44@sha256:1ff9eb02e4e2d7fb1175becac7139b2960c4fdcccedce81c86ec25b98ef3124d

RUN find /etc/yum.repos.d -type f ! -name fedora.repo ! -name fedora-updates.repo -delete \
 && dnf -y --setopt=install_weak_deps=False install \
      rpm-build systemd-rpm-macros \
      gcc make perl-interpreter python3 \
      git-core curl tar gzip xz zstd cpio findutils diffutils patch which \
      bc bison flex dwarves dtc openssl openssl-devel elfutils-libelf-devel kmod ccache \
 && if [ "$(uname -m)" = x86_64 ]; then dnf -y --setopt=install_weak_deps=False install gcc-aarch64-linux-gnu binutils-aarch64-linux-gnu; fi \
 && dnf -y --setopt=install_weak_deps=False upgrade zstd libzstd \
 && [ "$(rpm -q --qf '%{VERSION}-%{RELEASE}' zstd)" = "$(rpm -q --qf '%{VERSION}-%{RELEASE}' libzstd)" ] \
 && zstd --version \
 && dnf clean all

ENV MICROOS_MARCH="-march=armv8.2-a+fp16+dotprod+rcpc -mtune=cortex-a77"
