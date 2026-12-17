# The deploys CLI on Linux, for CI. Build from the repository root:
#   docker build -f integrations/docker/Dockerfile -t deploys .
# A schedule in a container (read-only jobs, a heartbeat): Dockerfile.cron, on top of this image.
# Run (keys from the environment, never baked into the image):
#   docker run --rm -e VERCEL_TOKEN -e RENDER_API_KEY -e GH_TOKEN \
#     -v "$PWD/deploys-config:/config" deploys changed --json
# Pinned by digest (the multi-arch index), so a rebuild gets the same base. To update:
#   docker buildx imagetools inspect node:26-bookworm-slim   (the Digest: line; the tag must stay the one in FROM)
FROM node:26-bookworm-slim@sha256:c54438ba7af5c051f986abcbd084d07111a0c442343f3c27941806a4dddcb57c

ARG VERCEL_CLI_VERSION=65.12.1
# WITH_VERCEL=0 leaves the Vercel CLI out (about 250 MB less): for Render, Netlify and the other hosts that need only curl.
ARG WITH_VERCEL=1

# bsdextrautils has `column`, used by the table output of status and the lists.
# gh comes from GitHub's own apt repo (Debian's is far behind), as cli/cli's docs/install_linux.md says.
RUN apt-get update \
 && apt-get install -y --no-install-recommends bash jq curl ca-certificates git bsdextrautils \
 && mkdir -p -m 755 /etc/apt/keyrings \
 && curl -fsSL -o /etc/apt/keyrings/githubcli-archive-keyring.gpg https://cli.github.com/packages/githubcli-archive-keyring.gpg \
 && chmod go+r /etc/apt/keyrings/githubcli-archive-keyring.gpg \
 && echo "deb [arch=$(dpkg --print-architecture) signed-by=/etc/apt/keyrings/githubcli-archive-keyring.gpg] https://cli.github.com/packages stable main" > /etc/apt/sources.list.d/github-cli.list \
 && apt-get update \
 && apt-get install -y --no-install-recommends gh \
 && rm -rf /var/lib/apt/lists/* \
 && if [ "$WITH_VERCEL" = 1 ]; then npm install -g --no-fund --no-audit "vercel@${VERCEL_CLI_VERSION}" && npm cache clean --force; fi

# OCI labels: GitHub links the package to the repository by org.opencontainers.image.source. The release workflow can pass
# --build-arg IMAGE_VERSION=… --build-arg IMAGE_REVISION=… ; without them the two stay "dev" / "unknown".
ARG IMAGE_VERSION=dev
ARG IMAGE_REVISION=unknown
LABEL org.opencontainers.image.title="deploys" \
      org.opencontainers.image.description="The Deploy Center command line (deploys) for CI: what is waiting to ship, across your hosts." \
      org.opencontainers.image.source="https://github.com/Pschmetzer/deploy-center" \
      org.opencontainers.image.licenses="MIT" \
      org.opencontainers.image.version="$IMAGE_VERSION" \
      org.opencontainers.image.revision="$IMAGE_REVISION"

COPY deploys /usr/local/bin/deploys
# VERSION next to the script, so `deploys --version` names the release.
COPY VERSION /usr/local/bin/VERSION
# The platforms, one file each. DEPLOYS_DIR says where they are (not next to the script here).
COPY providers /usr/local/lib/deploys/providers
# lib/ (team mode, GitLab) is found next to the script itself.
COPY lib /usr/local/bin/lib
# The HEALTHCHECK script: reads only, never asks the network (integrations/docker/README.md).
COPY integrations/docker/healthcheck.sh /usr/local/bin/deploys-healthcheck
RUN chmod 0755 /usr/local/bin/deploys /usr/local/bin/deploys-healthcheck && chmod 0644 /usr/local/lib/deploys/providers/*.sh
ENV DEPLOYS_DIR=/usr/local/lib/deploys

# Config (vercel-repos.json, vercel-team, ignored.json) lives in a volume, not in the image.
ENV DEPLOYS_CONFIG=/config USER=node
RUN mkdir -p /config && chown node:node /config
USER node
WORKDIR /home/node

# For a container that stays up (the cron variant, a compose service). A one-off `docker run` is gone before it matters.
HEALTHCHECK --interval=60s --timeout=10s --start-period=10s --retries=3 CMD ["/usr/local/bin/deploys-healthcheck"]

ENTRYPOINT ["deploys"]
CMD ["doctor"]
