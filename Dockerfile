FROM eclipse-temurin:17-jre-jammy

ENV DEBIAN_FRONTEND=noninteractive

# ffmpeg  -> required by lavasrc/flowerytts + yt-dlp remuxing
# python3 -> yt-dlp runtime (pip-installed build, auto-updatable)
# curl/ca-certificates -> healthchecks + TLS
RUN apt-get update \
 && apt-get install -y --no-install-recommends \
      curl ca-certificates ffmpeg python3 python3-pip tini \
 && rm -rf /var/lib/apt/lists/*

# yt-dlp at the exact path application.yml expects (/home/container/bin/yt-dlp)
RUN mkdir -p /home/container/bin \
 && curl -fsSL -o /home/container/bin/yt-dlp \
      https://github.com/yt-dlp/yt-dlp/releases/latest/download/yt-dlp \
 && chmod +x /home/container/bin/yt-dlp \
 && ln -sf /home/container/bin/yt-dlp /usr/local/bin/yt-dlp \
 && /home/container/bin/yt-dlp --version

WORKDIR /opt/lavalink
COPY server.jar application.yml ./
COPY plugins ./plugins
RUN mkdir -p ./logs

# JVM tuning for a 512 MB Render free instance:
#   heap 380m + metaspace cap 128m + direct buffers 96m + serial GC (least overhead)
ENV JAVA_MAX_MEM=380m \
    JAVA_MIN_MEM=96m \
    JAVA_METASPACE=128m \
    JAVA_DIRECT_MEM=96m

EXPOSE 3001

ENTRYPOINT ["/usr/bin/tini", "--"]
# Render injects $PORT -> Spring Boot reads --server.port
CMD ["sh", "-c", "exec java -Xms${JAVA_MIN_MEM} -Xmx${JAVA_MAX_MEM} -XX:MaxMetaspaceSize=${JAVA_METASPACE} -XX:MaxDirectMemorySize=${JAVA_DIRECT_MEM} -XX:+UseSerialGC -XX:+ExitOnOutOfMemoryError -XX:TieredStopAtLevel=1 -Djava.security.egd=file:/dev/./urandom -jar server.jar --server.port=${PORT:-3001}"]
