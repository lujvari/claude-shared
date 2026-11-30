COPY --link --chown=1000:1000 --from=feat-terraform /opt/tfenv /opt/tfenv
COPY --link --chown=1000:1000 --from=feat-terraform /opt/tofuenv /opt/tofuenv
RUN ln -s /opt/tfenv/bin/tfenv /usr/local/bin/tfenv \
 && ln -s /opt/tfenv/bin/terraform /usr/local/bin/terraform \
 && ln -s /opt/tofuenv/bin/tofuenv /usr/local/bin/tofuenv \
 && ln -s /opt/tofuenv/bin/tofu /usr/local/bin/tofu
