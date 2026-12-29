# Build environment for the Game Bub 32X core: Vivado (synthesis/implementation), Questa
# Starter (the testbenches in sim/) and Verilator (lint and the open-source sim fallback).
#
# The image holds only the operating system, the libraries the vendor tools need and Verilator.
# Vivado and Questa are installed by tools/container/run.sh from ../installers into a host
# directory mounted at /opt/eda, so the ~40 GB of vendor tools are not baked into an image
# layer and survive image rebuilds. See tools/container/README.md.
#
# Ubuntu 22.04: supported by Vivado 2023.1-2025.x and by Intel's Questa (Quartus 23-25), and it
# still ships libtinfo5/libncurses5, without which Vivado hangs at "Generating installed device
# list". Override with --build-arg BASE_IMAGE=... only if your installer needs something else.
ARG BASE_IMAGE=ubuntu:22.04

######## Verilator 5 from source (22.04's package is 4.038, which has no --timing)
FROM ${BASE_IMAGE} AS verilator
ARG VERILATOR_VERSION=v5.032
RUN apt-get update && DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends \
        ca-certificates git autoconf bison flex g++ make perl python3 help2man \
        libfl-dev libfl2 zlib1g-dev ccache numactl \
    && rm -rf /var/lib/apt/lists/*
RUN git clone --depth 1 --branch ${VERILATOR_VERSION} https://github.com/verilator/verilator.git /tmp/verilator \
    && cd /tmp/verilator && autoconf && ./configure --prefix=/opt/verilator \
    && make -j"$(nproc)" && make install && rm -rf /tmp/verilator

######## Final image
FROM ${BASE_IMAGE}
ARG USER_UID=1000
ARG USER_GID=1000

# Vivado: libtinfo5/libncurses5, X11/GTK libraries for the GUI and webtalk, locales.
# Questa: 32/64-bit X and font libraries, libxft, libxext. Plus the repo's own tooling, and a JDK and
# curl for the Game Bub framework's Chisel build (mill downloads itself with curl).
RUN dpkg --add-architecture i386 && apt-get update && DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends \
        ca-certificates locales sudo tzdata \
        bash coreutils diffutils file findutils gawk git make patch python3 python3-pip \
        unzip xz-utils bzip2 gzip tar wget curl xvfb openjdk-21-jdk-headless \
        g++ make ccache libfl2 zlib1g perl \
        libtinfo5 libncurses5 libncursesw5 libx11-6 libxext6 libxrender1 libxtst6 libxi6 \
        libxft2 libxss1 libgtk2.0-0 libgtk-3-0 libasound2 libnss3 libsm6 libice6 libfreetype6 \
        libfontconfig1 libglib2.0-0 libxcursor1 libxrandr2 libxinerama1 libdbus-1-3 \
        libc6:i386 libncurses5:i386 libxft2:i386 libxext6:i386 libstdc++6:i386 \
        fontconfig fonts-dejavu-core \
    && locale-gen en_US.UTF-8 \
    && rm -rf /var/lib/apt/lists/*

COPY --from=verilator /opt/verilator /opt/verilator

# The framework's build_core.py imports edalize (version from framework/requirements.txt).
RUN pip3 install --no-cache-dir edalize==0.6.7

ENV LANG=en_US.UTF-8 \
    LC_ALL=en_US.UTF-8 \
    PATH=/opt/verilator/bin:$PATH

# A user with the host's UID/GID, so files written to the mounted repo keep their owner.
RUN (getent group ${USER_GID} || groupadd -g ${USER_GID} dev) \
    && useradd -m -u ${USER_UID} -g ${USER_GID} -s /bin/bash dev \
    && echo 'dev ALL=(ALL) NOPASSWD:ALL' > /etc/sudoers.d/dev

COPY entrypoint.sh /usr/local/bin/entrypoint.sh
RUN chmod 755 /usr/local/bin/entrypoint.sh
USER dev
WORKDIR /work/gamebub-32x
ENTRYPOINT ["/usr/local/bin/entrypoint.sh"]
CMD ["bash"]
