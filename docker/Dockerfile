# Fresh Debian/Ubuntu host with a sudo-capable user, the shell configuration
# copied to ~/.shell and this repo to ~/git/provision, mirroring what
# `deploy --host` leaves on a new machine. The build context (run-docker makes
# it) holds both trees as shell/ and provision/.
ARG BASE=debian:12
FROM ${BASE}
ARG USER=tester
RUN apt-get update \
 && DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends sudo \
 && rm -rf /var/lib/apt/lists/* \
 && useradd -m -s /bin/bash "$USER" \
 && printf '%s ALL=(ALL) NOPASSWD:ALL\n' "$USER" > "/etc/sudoers.d/$USER"
USER ${USER}
WORKDIR /home/${USER}
COPY --chown=${USER}:${USER} shell /home/${USER}/.shell
COPY --chown=${USER}:${USER} provision /home/${USER}/git/provision
