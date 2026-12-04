#!/bin/bash
set -o errexit

nono pull nolabs-ai/opencode

exec nono run \
    --profile nolabs-ai/opencode \
    --read $HOME/.local/libexec/opencode/ \
    --allow-file $HOME/.local/bin/opencode \
    --allow-file $HOME/.local/share/opencode/log/opencode.log \
    --allow $PWD \
    -- opencode
