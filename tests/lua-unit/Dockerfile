# Entorno reproducible para correr specs de busted con acceso REAL a ngx.re (PCRE con
# lookbehind/lookahead) tal y como lo usan los plugins de APISIX -- sin necesidad de
# levantar nginx/APISIX completo ni mockear ngx.re. Se ejecuta con 'resty' (el propio
# runtime LuaJIT/OpenResty en modo standalone), que da acceso a ngx.re y ngx.log fuera
# de una peticion HTTP real. Lo que SI necesita una peticion real (ngx.req.*, ngx.var.*)
# queda deliberadamente fuera de estos specs -- ver apisix/plugins/lib/soe_core.lua.
FROM openresty/openresty:alpine

RUN apk add --no-cache lua5.1-busted luarocks5.1 perl \
    && luarocks-5.1 install lua_cliargs

ENV LUA_PATH="/usr/share/lua/5.1/?.lua;/usr/share/lua/5.1/?/init.lua;;"
ENV LUA_CPATH="/usr/lib/lua/5.1/?.so;;"

WORKDIR /work
ENTRYPOINT ["resty", "/usr/bin/busted-5.1"]
CMD ["apisix/plugins/spec"]
