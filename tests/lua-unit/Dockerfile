FROM openresty/openresty:alpine

RUN apk add --no-cache lua5.1-busted luarocks5.1 perl \
    && luarocks-5.1 install lua_cliargs

ENV LUA_PATH="/usr/share/lua/5.1/?.lua;/usr/share/lua/5.1/?/init.lua;;"
ENV LUA_CPATH="/usr/lib/lua/5.1/?.so;;"

WORKDIR /work
ENTRYPOINT ["resty", "/usr/bin/busted-5.1"]
CMD ["apisix/plugins/spec"]
