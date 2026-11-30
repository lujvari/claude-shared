COPY --link --from=feat-sql /opt/sqlcmd /opt/sqlcmd
COPY --link --from=feat-sql /opt/sqlpackage /opt/sqlpackage
RUN ln -s /opt/sqlcmd/sqlcmd /usr/local/bin/sqlcmd \
 && ln -s /opt/sqlpackage/sqlpackage /usr/local/bin/sqlpackage
