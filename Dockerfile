FROM eclipse-temurin:17-jre-jammy

ENV DEBIAN_FRONTEND=noninteractive

# ---- STEP 1: OS packages (this layer already passed on Render) -----------
# ffmpeg    -> lavasrc / flowerytts transcoding
# python3   -> yt-dlp runtime interpreter
# tini      -> PID 1 signal handling (clean Render shutdown)
# curl/ca-certificates -> healthcheck + yt-dlp lazy fetch
RUN echo "### STEP1_BEGIN" \
 && apt-get update \
 && apt-get install -y --no-install-recommends \
      curl ca-certificates ffmpeg python3 tini \
 && apt-get clean \
 && rm -rf /var/lib/apt/lists/* \
 && echo "### STEP1_OK"

# ---- STEP 2: prepare yt-dlp target dir (NO network at build time) --------
# The previous build died here: `apt-get install python3-pip` + `pip3 install
# yt-dlp` could not reach PyPI from Render's build network (exit 1). Nothing
# is downloaded during the build any more — the binary is fetched at runtime
# in the background, so a blocked mirror can never fail a deploy again.
RUN mkdir -p /home/container/bin /opt/lavalink/logs && echo "### STEP2_OK"

WORKDIR /opt/lavalink

COPY server.jar application.yml ./
COPY plugins ./plugins
RUN echo "### FILES_OK"

# ---- STEP 3: JVM sizing for the 512 MB Render free instance --------------
# heap 420m + metaspace 96m + direct 32m; metaspace/direct are caps, not
# reservations, so RSS lands inside 512 MB with room left for audio/REST
# buffers. Serial GC + TieredStopAtLevel=1 + CICompilerCount=1 = fastest cold
# start (Render free tier spins down after ~15 min idle).
ENV JAVA_MAX_MEM=420m \
    JAVA_MIN_MEM=160m \
    JAVA_METASPACE=96m \
    JAVA_DIRECT_MEM=32m \
    JAVA_OPTS_EXTRA="-XX:+PerfDisableSharedMem -XX:CICompilerCount=1 -Xshare:auto"

EXPOSE 3001

ENTRYPOINT ["/usr/bin/tini", "--"]
# 1. chmod + link any already-present yt-dlp
# 2. background fetch (never blocks boot, never fails the container)
# 3. exec java immediately -> fastest possible cold start
# 4. Render injects $PORT -> Spring Boot reads --server.port
CMD ["sh", "-c", "chmod +x /home/container/bin/yt-dlp 2>/dev/null; ln -sf /home/container/bin/yt-dlp /usr/local/bin/yt-dlp 2>/dev/null; ( for U in https://github.com/yt-dlp/yt-dlp/releases/latest/download/yt-dlp https://yt-dlp.org/downloads/yt-dlp; do if curl -fsSL --retry 2 --connect-timeout 10 --max-time 120 -o /home/container/bin/yt-dlp.tmp \"$U\"; then mv /home/container/bin/yt-dlp.tmp /home/container/bin/yt-dlp; chmod +x /home/container/bin/yt-dlp; echo \"[yt-dlp] installed from $U\"; break; fi; done; rm -f /home/container/bin/yt-dlp.tmp ) >/dev/null 2>&1 & exec java -Xms${JAVA_MIN_MEM} -Xmx${JAVA_MAX_MEM} -XX:MaxMetaspaceSize=${JAVA_METASPACE} -XX:MaxDirectMemorySize=${JAVA_DIRECT_MEM} -XX:+UseSerialGC -XX:+ExitOnOutOfMemoryError -XX:TieredStopAtLevel=1 ${JAVA_OPTS_EXTRA} -Djava.security.egd=file:/dev/./urandom -jar server.jar --server.port=${PORT:-3001}"]
