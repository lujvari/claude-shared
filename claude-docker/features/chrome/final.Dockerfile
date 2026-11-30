# Chrome runtime libraries for the headless Chrome for Testing binary.
# Exactly the shared objects `ldd chrome` reports as NEEDED, plus libnss3/libnspr4
# (Chrome dlopens NSS, so ldd misses them) and fonts-liberation so headless
# rendering has a font. --no-install-recommends keeps it to the closure; far
# leaner than google-chrome-stable, which also pulls systemd-sysv/wget/perl.
# Installed on every arch, as before the split.
RUN --mount=type=cache,target=/var/cache/apt,sharing=locked \
    --mount=type=cache,target=/var/lib/apt,sharing=locked \
    rm -f /etc/apt/apt.conf.d/docker-clean \
 && echo 'Binary::apt::APT::Keep-Downloaded-Packages "true";' > /etc/apt/apt.conf.d/keep-cache \
 && apt-get update \
 && apt-get install -y --no-install-recommends \
      libx11-6 libxcomposite1 libxdamage1 libxext6 libxfixes3 libxrandr2 \
      libasound2t64 libatk1.0-0t64 libatk-bridge2.0-0t64 libatspi2.0-0t64 \
      libcairo2 libcups2t64 libdbus-1-3 libgbm1 libglib2.0-0t64 \
      libpango-1.0-0 libxcb1 libxkbcommon0 libnss3 libnspr4 fonts-liberation

COPY --link --from=feat-chrome /opt/chrome /opt/chrome
# chromedriver on PATH, and `google-chrome` linked to the --no-sandbox wrapper
# too: chromedriver launches the browser itself and finds it by searching PATH
# for that name, so without the link it would either fail to locate Chrome or
# start it with the namespace sandbox enabled, which cannot initialise in this
# container. x86_64 only, like the browser.
RUN if [ "$(uname -m)" = x86_64 ]; then \
      ln -s /opt/chrome/chromedriver-linux64/chromedriver /usr/local/bin/chromedriver \
   && ln -s /opt/chrome/chrome-wrapper /usr/local/bin/google-chrome; \
    fi

# The --no-sandbox wrapper, read by Flutter and by Playwright scripts (absent
# on non-x86_64, where Flutter just reports Chrome as unavailable).
ENV CHROME_EXECUTABLE=/opt/chrome/chrome-wrapper
