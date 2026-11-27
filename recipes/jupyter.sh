#!/usr/bin/env bash
# jupyter: JupyterLab with vim keys, plus notebook, console and voila in the
# same uv tool environment.
# https://github.com/jupyterlab/jupyterlab, https://github.com/jupyterlab-contrib/jupyterlab-vim

install() {
  uv tool install jupyterlab --with jupyterlab-vim \
    --with-executables-from notebook,jupyter-console,voila
}
