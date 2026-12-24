FROM eclipse-temurin:17-jre-jammy

ENV DEBIAN_FRONTEND=noninteractive

# ---- STEP 1: OS packages -------------------------------------------------
# ffmpeg    -> lavasrc / flowerytts / yt-dlp remuxing
# python3   -> yt-dlp runtime
# tini      -> PID 1 signal handling (clean Render shutdown)
# curl/ca-certificates -> healthchecks + TLS
RUN echo "### STEP1_BEGIN" \
 && apt-get update \
 && apt-get install -y --no-install-recommends \
      curl ca-certificates ffmpeg python3 python3-pip tini \
 && apt-get clean \
 && rm -rf /var/lib/apt/lists/* \
 && echo "### STEP1_OK"

# ---- STEP 2: yt-dlp ------------------------------------------------------
# Installed from PyPI instead of the GitHub release asset, because shared
# cloud build IPs frequently get 403/429 from github.com/.../releases and
# that alone killed the previous build. pip3 is retried without PEP 668
# protection as a fallback, and the binary is symlinked to the exact path
# application.yml expects (/home/container/bin/yt-dlp).
RUN echo "### STEP2_BEGIN" \
 && apt-get update -qq && apt-get install -y --no-install-recommends python3-pip \
 && mkdir -p /home/container/bin \
 && ( pip3 install --no-cache-dir --upgrade yt-dlp \
      || pip3 install --no-cache-dir --break-system-packages --upgrade yt-dlp ) \
 && YTDLP_BIN="$(command -v yt-dlp || echo /usr/local/bin/yt-dlp)" \
 && ln -sf "$YTDLP_BIN" /usr/local/bin/yt-dlp \
 && ln -sf "$YTDLP_BIN" /home/container/bin/yt-dlp \
 && rm -rf /var/lib/apt/lists/* \
 && echo "yt-dlp version:" && /home/container/bin/yt-dlp --version \
 && echo "### STEP2_OK"

WORKDIR /opt/lavalink

COPY server.jar application.yml ./
COPY plugins ./plugins
RUN mkdir -p ./logs && echo "### FILES_OK"

# ---- STEP 3: JVM sizing for the 512 MB Render free instance --------------
# Budget: heap 420m + metaspace 96m + direct 32m + JVM/GC/threads overhead
# ~= 590m virtual, but metaspace/direct are caps not reservations, so the
# resident set lands comfortably inside 512 MB while leaving REST/audio
# buffers room. Serial GC + tiered level 1 = fastest cold start (Render
# free tier spins down after 15 min, so boot speed matters most).
ENV JAVA_MAX_MEM=420m \
    JAVA_MIN_MEM=160m \
    JAVA_METASPACE=96m \
    JAVA_DIRECT_MEM=32m \
    JAVA_OPTS_EXTRA="-XX:+PerfDisableSharedMem -XX:CICompilerCount=1 -Xshare:auto"

EXPOSE 3001

ENTRYPOINT ["/usr/bin/tini", "--"]
# Render injects $PORT -> Spring Boot reads --server.port
CMD ["sh", "-c", "exec java -Xms${JAVA_MIN_MEM} -Xmx${JAVA_MAX_MEM} -XX:MaxMetaspaceSize=${JAVA_METASPACE} -XX:MaxDirectMemorySize=${JAVA_DIRECT_MEM} -XX:+UseSerialGC -XX:+ExitOnOutOfMemoryError -XX:TieredStopAtLevel=1 ${JAVA_OPTS_EXTRA} -Djava.security.egd=file:/dev/./urandom -jar server.jar --server.port=${PORT:-3001}"]
