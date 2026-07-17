FROM apache/apisix:3.16.0-debian
USER root
RUN apt-get update && apt-get install -y curl && rm -rf /var/lib/apt/lists/*
# NOTA: la imagen oficial monta /usr/local/apisix/logs como VOLUME world-writable
# (777, dueño 636), así que cualquier chown/chmod aqui se DESCARTA. El worker (nobody)
# puede escribir gracias a ese 777; la rotacion lo maneja con 'su root root' en logrotate.

# Imagen AUTOCONTENIDA: config y plugins van DENTRO (lo que pedirá producción/K8s, donde
# no hay bind-mounts del repo). En dev, docker-compose.yml sigue montándolos encima para
# editar en caliente; en casi-prod solo se monta el apisix.yaml generado (upstreams->mock).
COPY config.yaml apisix.yaml /usr/local/apisix/conf/
COPY plugins/*.lua /usr/local/apisix/apisix/plugins/