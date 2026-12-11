# noxpkg — çok-aşamalı, NATIVE arm64 build (bu Mac VE Mac mini M4 HER
# İKİSİ de Apple Silicon; OrbStack'in kendi arm64 Linux VM'i ÜZERİNDEN
# --platform=linux/amd64/QEMU emülasyonuna HİÇ GEREK YOK — bkz. proje
# belleği "noxc add/delete/publish + noxpkg merkezi sunucusu" planı).
#
# `noxc build`in HİÇBİR çapraz-derleme (`--target`) desteği OLMADIĞINDAN
# (derleyicinin KENDİ host mimarisine KİLİTLİ, doğrulandı) TÜM toolchain
# (Zig + kaynaktan derlenen QBE + `noxc`nin KENDİSİ) BU imajın İÇİNDE,
# NATIVE olarak inşa edilir — `.github/workflows/ci.yml`nin `aarch64-
# linux` matris satırıyla BİREBİR AYNI Zig/QBE sürüm+URL'leri.
#
# Build bağlamı DEPO KÖKÜ olmalı (compiler/stdlib/runtime gerekir):
#   docker build -f services/noxpkg/Dockerfile -t noxpkg:latest .

FROM debian:bookworm-slim AS toolchain
RUN apt-get update && apt-get install -y --no-install-recommends \
      curl xz-utils build-essential ca-certificates python3 \
    && rm -rf /var/lib/apt/lists/*

RUN curl -sSL -o /tmp/zig.tar.xz https://ziglang.org/download/0.16.0/zig-aarch64-linux-0.16.0.tar.xz \
    && tar xf /tmp/zig.tar.xz -C /opt \
    && mv /opt/zig-aarch64-linux-0.16.0 /opt/zig \
    && rm /tmp/zig.tar.xz
ENV PATH="/opt/zig:${PATH}"

# QBE kaynağı depoda (c9x.me kesintisi; bkz. third_party/qbe/NOX_VENDOR.md). v2.9.1: CI/release ile aynı yamalı derleme (scripts/patch_qbe.py).
COPY third_party/qbe/ /qbe-build/third_party/qbe/
COPY scripts/build_qbe.sh scripts/patch_qbe.py /qbe-build/scripts/
RUN bash /qbe-build/scripts/build_qbe.sh /usr/local/bin/qbe && rm -rf /qbe-build

WORKDIR /src
COPY . .
RUN zig build -Doptimize=ReleaseFast

WORKDIR /src/services/noxpkg
RUN mkdir -p /app && /src/zig-out/bin/noxc build -o /app/noxpkg main.nox

# ---- Çalışma zamanı imajı ----
FROM debian:bookworm-slim AS runtime
# `nox.sqlite` libsqlite3'ü ilk `open()` çağrısında yükler. Derleme
# `-lsqlite3` eklemez; kütüphane imajda hazır olmalıdır.
# `ca-certificates`: noxpkg, `noxc login` için GitHub'a (api.github.com, github.com) HTTPS ile bağlanır (bkz. github.nox). Debian slim imajında CA deposu
# yoktur; eksikse TLS doğrulaması hemen başarısız olur ve giriş "Could not reach GitHub" ile düşer (yerel duman testi ana makinenin sertifikalarını
# kullandığından bunu GÖSTERMEZ — 2026-11-04'te canlıda yakalandı).
RUN apt-get update && apt-get install -y --no-install-recommends libsqlite3-0 ca-certificates \
    && rm -rf /var/lib/apt/lists/*
COPY --from=toolchain /app/noxpkg /app/noxpkg
COPY services/noxpkg/static /app/static
COPY services/noxpkg/data/index.example.json /app/data/index.example.json
WORKDIR /app
EXPOSE 8080
ENTRYPOINT ["/app/noxpkg"]
