# Python Playwright in the system Python (pulled in by nodejs in the base). It
# drives the chrome feature's Chrome for Testing, so no Playwright browser is
# downloaded:
#   p.chromium.launch(executable_path=os.environ["CHROME_EXECUTABLE"])
# The build fails if its Chromium major differs from the pinned Chrome's,
# which the chrome stage records in /opt/chrome/VERSION.
# A final-stage step only: it installs into the system Python. uv's cache is a
# cache mount outside /home (HOME is not usable here), and UV_LINK_MODE=copy
# because the cache sits on another filesystem than the site-packages.
COPY playwright/requirements.txt /tmp/playwright-requirements.txt
RUN --mount=type=cache,target=/var/cache/uv \
    set -e; \
    UV_CACHE_DIR=/var/cache/uv UV_LINK_MODE=copy \
      uv pip install --system --break-system-packages \
      --require-hashes -r /tmp/playwright-requirements.txt; \
    rm /tmp/playwright-requirements.txt; \
    CFT=$(cat /opt/chrome/VERSION); \
    PW=$(python3 -c 'import json, pathlib, playwright; f = pathlib.Path(playwright.__file__).parent / "driver/package/browsers.json"; print(next(b["browserVersion"] for b in json.loads(f.read_text())["browsers"] if b["name"] == "chromium"))'); \
    [ "${PW%%.*}" = "${CFT%%.*}" ] \
      || { echo "playwright targets Chromium $PW, bundled Chrome is $CFT" >&2; exit 1; }
