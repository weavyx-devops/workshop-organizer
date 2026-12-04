#!/usr/bin/env bash
# Script de tests unifié : détecte le type de projet (Gradle ou npm), nettoie,
# vérifie les dépendances, lance les tests et copie les rapports JUnit XML
# dans test-results/.
# Codes de sortie : 0 succès ; 2 type inconnu ; 3 dépendance manquante ;
# 4 aucun rapport produit ; autre : code renvoyé par l'outil de test.
# Pas de « set -e » : un échec des tests ne doit pas empêcher la copie des rapports.
set -uo pipefail

# Dossiers : rapports unifiés, et sortie de karma-junit-reporter (karma.conf.js)
RESULTS_DIR="test-results"
KARMA_JUNIT_DIR="reports"

# Affichage des messages, et sortie en erreur avec un code donné
log() { echo "[run-tests] $*"; }
fail() {
  local code="$1"
  shift
  echo "[run-tests] ERREUR : $*" >&2
  exit "$code"
}

# Se placer dans le dossier du script, quel que soit le dossier d'appel
cd "$(dirname "${BASH_SOURCE[0]}")" || fail 1 "impossible d'accéder au dossier du script"

# Détection du type de projet : Gradle testé avant npm
if [[ -f build.gradle ]]; then
  PROJECT_TYPE="gradle"
elif [[ -f package.json ]]; then
  PROJECT_TYPE="npm"
else
  fail 2 "type de projet inconnu : ni build.gradle ni package.json dans $(pwd)"
fi
log "Type de projet détecté : ${PROJECT_TYPE}"

# Nettoyage des rapports précédents, puis recréation de test-results/ vide
log "Nettoyage des rapports précédents"
rm -rf "$RESULTS_DIR"
if [[ "$PROJECT_TYPE" == "npm" ]]; then
  rm -rf "$KARMA_JUNIT_DIR"
fi
mkdir -p "$RESULTS_DIR"

# Vérification qu'une commande est disponible dans le PATH
require_cmd() {
  command -v "$1" >/dev/null 2>&1 || fail 3 "dépendance manquante : $1 introuvable dans le PATH"
}

# Vérification des dépendances propres à chaque type de projet
log "Vérification des dépendances"
if [[ "$PROJECT_TYPE" == "gradle" ]]; then
  require_cmd java
  [[ -x ./gradlew ]] || fail 3 "dépendance manquante : ./gradlew absent ou non exécutable"
else
  require_cmd node
  require_cmd npm
  if [[ ! -d node_modules ]]; then
    log "node_modules/ absent : installation par npm ci"
    npm ci || fail 3 "dépendance manquante : node_modules/ (échec de npm ci)"
  fi
  # Chrome requis par Karma : CHROME_BIN, sinon premier exécutable trouvé
  if [[ -z "${CHROME_BIN:-}" ]]; then
    for candidate in google-chrome google-chrome-stable chromium chromium-browser; do
      if command -v "$candidate" >/dev/null 2>&1; then
        CHROME_BIN="$(command -v "$candidate")"
        export CHROME_BIN
        break
      fi
    done
  fi
  [[ -n "${CHROME_BIN:-}" ]] || fail 3 "dépendance manquante : Chrome (CHROME_BIN non défini, et ni google-chrome, google-chrome-stable, chromium ni chromium-browser dans le PATH)"
  log "Chrome utilisé : ${CHROME_BIN}"
fi

# Lancement des tests en conservant leur code de retour
log "Lancement des tests"
if [[ "$PROJECT_TYPE" == "gradle" ]]; then
  ./gradlew --no-daemon clean test
  TEST_STATUS=$?
  REPORTS_SRC="build/test-results/test"
else
  npm test -- --watch=false --browsers=ChromeHeadless
  TEST_STATUS=$?
  REPORTS_SRC="$KARMA_JUNIT_DIR"
fi
log "Code de retour des tests : ${TEST_STATUS}"

# Copie des rapports JUnit XML vers test-results/, même en cas d'échec
shopt -s nullglob
reports=("$REPORTS_SRC"/*.xml)
if (( ${#reports[@]} > 0 )); then
  cp -- "${reports[@]}" "$RESULTS_DIR"/
  log "${#reports[@]} rapport(s) copié(s) de ${REPORTS_SRC}/ vers ${RESULTS_DIR}/"
else
  log "Aucun rapport JUnit XML trouvé dans ${REPORTS_SRC}/"
fi

# Code de sortie final
if (( TEST_STATUS != 0 )); then
  log "Échec des tests (code ${TEST_STATUS})"
  exit "$TEST_STATUS"
fi
copied=("$RESULTS_DIR"/*.xml)
if (( ${#copied[@]} == 0 )); then
  fail 4 "tests terminés sans rapport JUnit XML dans ${RESULTS_DIR}/"
fi
log "Succès : ${#copied[@]} rapport(s) dans ${RESULTS_DIR}/"
exit 0
