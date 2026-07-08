FROM apache/apisix:3.16.0-debian
USER root
RUN apt-get update && apt-get install -y curl && rm -rf /var/lib/apt/lists/*
# NOTA: la imagen oficial monta /usr/local/apisix/logs como VOLUME world-writable
# (777, dueño 636), así que cualquier chown/chmod aqui se DESCARTA. El worker (nobody)
# puede escribir gracias a ese 777; la rotacion lo maneja con 'su root root' en logrotate.

# Plugins personalizados HORNEADOS en la imagen (incluye lib/ con la logica pura).
# Antes se montaban fichero a fichero en docker-compose, lo que obligaba a anadir un
# mount por cada .lua nuevo (p.ej. lib/soe.lua) -- un acoplamiento fragil. Copiarlos da
# una imagen inmutable (mas sana para produccion) y elimina ese papercut. COPY FUSIONA
# con los plugins nativos de APISIX (no reemplaza el directorio).
COPY plugins/ /usr/local/apisix/apisix/plugins/