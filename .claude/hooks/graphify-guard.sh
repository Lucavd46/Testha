#!/usr/bin/env bash
# Enveloppe des hooks PreToolUse de graphify (installés par `graphify install --project`).
# Si graphify n'est pas (encore) installé dans le conteneur, le hook ne fait rien
# au lieu d'afficher une erreur à chaque appel d'outil.
export PATH="$HOME/.local/bin:$PATH"
command -v graphify >/dev/null 2>&1 || exit 0
exec graphify hook-guard "$@"
