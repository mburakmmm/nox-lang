# noxlang.com — çok aşamalı build. Bağlam DEPO KÖKÜ olmalı (docs/, assets/, scripts/, selfhost/ gerekir):
#   docker build -f services/noxlang-site/Dockerfile -t noxlang-site:latest .
#
# 1) tool  : Zig (yalnız çalışma zamanı) + QBE + Nox noxc (yayımlanmış tohumdan iki aşama, `sh scripts/build-noxc.sh`), Nyx uygulamasını
#            (main.nox) native derler. v2.4.0: Playground geçici olarak kapalı (Zig tarayıcı ön yüzü kaldırıldı; sayfa "yakında" der).
# 2) site  : docs/ + site/ -> public/ (scripts/build_site.py; Python yalnızca BU aşamada, çalışma zamanında YOK)
# 3) run   : debian-slim + libsqlite3 (Nyx bellek-içi SQLite açar) + tek ikili + public/

FROM debian:bookworm-slim AS tool
RUN apt-get update && apt-get install -y --no-install-recommends \
      curl xz-utils build-essential ca-certificates git python3 \
    && rm -rf /var/lib/apt/lists/*
# Zig, imajı derleyen makinenin mimarisine göre (aarch64: M4 / GitHub arm64 runner; x86_64: ordinary CI) indirilir.
RUN arch="$(uname -m)" \
    && curl -sSL -o /tmp/zig.tar.xz "https://ziglang.org/download/0.16.0/zig-${arch}-linux-0.16.0.tar.xz" \
    && tar xf /tmp/zig.tar.xz -C /opt && mv "/opt/zig-${arch}-linux-0.16.0" /opt/zig && rm /tmp/zig.tar.xz
ENV PATH="/opt/zig:${PATH}"
# QBE kaynağı depoda (c9x.me kesintisi; bkz. third_party/qbe/NOX_VENDOR.md). v2.9.1: CI/release ile aynı yamalı derleme (scripts/patch_qbe.py).
COPY third_party/qbe/ /qbe-build/third_party/qbe/
COPY scripts/build_qbe.sh scripts/patch_qbe.py /qbe-build/scripts/
RUN bash /qbe-build/scripts/build_qbe.sh /usr/local/bin/qbe && rm -rf /qbe-build
WORKDIR /src
COPY . .
# `-Dcpu` AÇIKÇA verilir (release.yml'deki arşivlerle AYNI sabit taban; bkz. v1.142.7): varsayılan, imajı derleyen makinenin NATIVE CPU'sudur. GitHub'ın arm64 runner'ında
# (Neoverse, SVE2 vb.) derlenen imaj Apple Silicon'da (Mac mini M4) ilk komutta SIGILL (çıkış 132) veriyordu; v2.0.171 imajı bu yüzden sağlıksız çıkıp geri alındı.
# Çalışma zamanı nesnesi (noxrt.o) ve ondan türeyen site ikilisi de bu tabana göre derlenir. aarch64: baseline, x86-64: x86_64_v2.
RUN case "$(uname -m)" in aarch64|arm64) cpu=baseline;; *) cpu=x86_64_v2;; esac \
    && sh scripts/build-noxc.sh -Dcpu="$cpu"
WORKDIR /src/services/noxlang-site
RUN /src/zig-out/bin/noxc fetch && mkdir -p /app && /src/zig-out/bin/noxc build -o /app/noxlang-site main.nox

FROM python:3.12-slim-bookworm AS site
RUN pip install --no-cache-dir "Markdown==3.11" "Pygments==2.21.0" "PyYAML==6.0.3"
WORKDIR /src
COPY docs ./docs
COPY assets ./assets
COPY scripts/build_site.py ./scripts/build_site.py
COPY install.sh install.ps1 build.zig.zon ./
COPY services/noxlang-site/site ./services/noxlang-site/site
RUN python3 scripts/build_site.py --out /public --wasm-lib /nonexistent

FROM debian:bookworm-slim AS runtime
RUN apt-get update && apt-get install -y --no-install-recommends libsqlite3-0 ca-certificates \
    && rm -rf /var/lib/apt/lists/* \
    && useradd --system --no-create-home --uid 10001 nox
COPY --from=tool /app/noxlang-site /app/noxlang-site
COPY --from=site /public /app/public
WORKDIR /app
ENV SITE_ROOT=/app/public
USER nox
EXPOSE 8080
ENTRYPOINT ["/app/noxlang-site"]
