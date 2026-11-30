COPY --link --from=feat-aws /usr/local/aws-cli /usr/local/aws-cli
# The links the installer made in the stage's /usr/local/bin.
RUN ln -s /usr/local/aws-cli/v2/current/bin/aws /usr/local/bin/aws \
 && ln -s /usr/local/aws-cli/v2/current/bin/aws_completer /usr/local/bin/aws_completer
