COPY --link --chown=1000:1000 --from=feat-flutter /opt/flutter /opt/flutter
RUN git config --system --add safe.directory /opt/flutter

# Flutter + Dart on PATH for the runtime user (claude); FLUTTER_ROOT lets the tool
# find its SDK. PUB_CACHE lives under $HOME so package downloads persist in the
# claude-code-root named volume across runs — the SDK itself is baked at /opt,
# not here. CHROME_EXECUTABLE comes from the chrome feature.
ENV FLUTTER_ROOT=/opt/flutter \
    PUB_CACHE=/home/claude/.pub-cache \
    PATH=/opt/flutter/bin:${PATH}
