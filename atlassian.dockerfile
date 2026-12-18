# syntax=docker/dockerfile:1
# The kit's scripts: the twg wrapper and the tenant cache helper (files/usr/local/bin). The pinned twg itself comes
# from an install hook, into /usr/local/libexec/sbx-kit-atlassian.
FROM debian:trixie-slim AS build
# The folders land over /usr of the sandbox: --chmod gives them a fixed mode, not the umask of a checkout.
COPY --chmod=0755 files/ /out/

FROM scratch
COPY --from=build /out /
