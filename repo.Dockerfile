# The programs of repo.sh and publish.sh. No secret key ever gets in here.
FROM debian:trixie-slim@sha256:faa19aad47c2bab02ff384beff2e98af8a452d6a089015a639b502e123d48979
RUN apt-get update && apt-get install -y --no-install-recommends ca-certificates createrepo-c curl dpkg-dev git gpg gpgv rpm && rm -rf /var/lib/apt/lists/*
COPY repo.sh /
ENTRYPOINT ["/repo.sh"]
