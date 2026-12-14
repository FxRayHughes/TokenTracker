FROM mcr.microsoft.com/dotnet/runtime-deps:8.0-bookworm-slim
ENV WINEDEBUG=-all WINEPREFIX=/opt/wine WINEDLLOVERRIDES=mscoree,mshtml=d
ARG DEBIAN_MIRROR=deb.debian.org
RUN sed -i "s|http://deb.debian.org|https://${DEBIAN_MIRROR}|g" /etc/apt/sources.list.d/debian.sources && \
    apt-get -o Acquire::Retries=4 update && \
    apt-get -o Acquire::Retries=4 install --no-install-recommends -y wine64 xvfb xauth fonts-liberation && \
    ln -s /usr/lib/wine/wine64 /usr/local/bin/wine && \
    ln -s /usr/lib/wine/wineserver64 /usr/local/bin/wineserver
COPY inno.exe i386.deb /opt/
ENV DISPLAY=:77
RUN echo '8a5a6711c3766a6e5fb74f280ba0e3551e719ce94538d901fdbd1f8f9920b3f0  /opt/inno.exe' | sha256sum -c - && \
    echo 'c992aad6a47d81b719514f5d06c5df10267f1e40a6f4f3b4e3f655cbbf308d57  /opt/i386.deb' | sha256sum -c - && \
    dpkg-deb -x /opt/i386.deb / && \
    sh -ec 'Xvfb :77 >/dev/null 2>&1 & /usr/lib/wine/wine64 winecfg -v win10; \
      cp -r /usr/lib/i386-linux-gnu/wine/i386-windows/. /opt/wine/drive_c/windows/syswow64/; \
      /usr/lib/wine/wine64 /opt/inno.exe /VERYSILENT /SUPPRESSMSGBOXES /NORESTART /SP- /ALLUSERS /DIR=C:\\Inno; \
      wineserver -w; test -f /opt/wine/drive_c/Inno/ISCC.exe'
WORKDIR /work
