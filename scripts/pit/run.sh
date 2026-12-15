#!/usr/bin/env bash

## MAIN script to be run for PiT tests
## for a list of arguments run the script with --help option

. `dirname $0`/../repos.sh
. `dirname $0`/lib/lib-args.sh
. `dirname $0`/lib/lib-start.sh
. `dirname $0`/lib/lib-demos.sh
. `dirname $0`/lib/lib-k8s-cc.sh
. `dirname $0`/lib/lib-k8s-dashboard.sh

set -o pipefail

## Default configuration
DEFAULT_PORT=8080
DEFAULT_TIMEOUT=300
## Quarkus version used by the demos listed with the _quarkus4 suffix
QUARKUS4_VERSION=4.0.2
## Mandrel used for their native images: Oracle GraalVM 25.0.4 lacks builder APIs Quarkus 4 calls
MANDREL_VERSION=25.0.4.1
START=`date +%s`
## starters and demos list is maintained in the repos.sh file
DEFAULT_STARTERS=`echo "$PRESETS$DEMOS" | grep ...`

## run an specific starter or demo
## $1: function to run (runStarter, runDemo)
## $2: starter or demo name
## $3: folder where the demo will be downloaded
run() {
  $1 "$2" "$3" "$PORT" "$VERSION" "$OFFLINE"
  _err=$?
  [ -n "$TEST" ] && cleanAll && printnl && return 0
  if [ $_err = 0 ]; then
    log "==== '$2' was build and tested successfuly ===="
    success="$success $2"
  else
    failed="$failed $2"
    err "==== Error testing '$2' ===="
  fi
  killAll
  cleanAll
  return $_err
}

## register a starter as failed when the java runtime it needs cannot be installed
runtimeError() {
  failed="$failed $1"
  err "==== Error installing the java runtime needed by '$1' ===="
  unsetJavaPath
}

## compute what starters to run based on the command line arguments
computeStarters() {
  ## Exclude starters beginning with the negated chart \!
  for i in `echo "$STARTERS" | tr ',' ' '`; do
    if expr "$i" : '!' >/dev/null; then
      STARTERS=`echo "$STARTERS" | sed -e 's|'"$i"'||g'`
      i="${i:1}"
      PRESETS=`echo "$PRESETS" | egrep -v "^$i$"`
      DEMOS=`echo "$DEMOS" | egrep -v "^$i$"`
    fi
  done
  ## If there are not any provided starter run all
  [ -z "$STARTERS" ] && STARTERS="$DEFAULT_STARTERS"
}

### MAIN
main() {
  _start=$START
  [ -n "$TEST" ] && HEAD="Showing PiT Commands" || HEAD="Executing PiT Tests"
  log "===================== $HEAD ====================================="

  ## Install playwright in the background (not used since there were some issues)
  # checkPlaywrightInstallation `computeAbsolutePath`/its/foo &

  ## Calculate which starters should be run based on the command line
  computeStarters

  ## Check which arguments are valid names of presets or demos
  for i in `echo "$STARTERS" | tr ',' ' '`
  do
    b=${i%%:*}
    if echo "$PRESETS" | grep -q "^$b$"; then
      presets="$presets $i"
    elif echo "$DEMOS" | grep -q "^$b$"; then
      demos="$demos $i"
    elif echo "$DEMOS" | grep -q "^$b:.*$"; then
      demos="$demos $i"
    fi
  done

  ## Create temporary folder for downloading and running starters
  pwd="$PWD"
  tmp="$pwd/tmp"
  mkdir -p "$tmp"

  ## Remove local copy of cached artifacts if not --no-clean option is provided
  [ -z "NO_CLEAN" ] && cleanM2 "$VERSION"

  ## Run presets (star.vaadin.com) or archetypes
  for i in $presets; do
    log -n "================= $HEAD for '$i' =================="
    if expr "$i" : '.*-hotswap' >/dev/null; then
      installJBRRuntime || { runtimeError "$i"; continue; }
    elif [ -n "$JDK" ]; then
      installJDKRuntime "$JDK" || { runtimeError "$i"; continue; }
    fi
    run runStarter "$i" "$tmp"
  done

  ## Run demos (proper starters in github)
  for i in $demos; do
    log -n "================= $HEAD for '$i' =================="
    unset QUARKUS4
    if expr "$i" : '.*_quarkus4' >/dev/null; then
      ## Run a Quarkus 3 demo on Quarkus 4, which the extension supports since 25.5 (vaadin/flow#28001)
      ## It can be combined with _native, e.g. base-starter-flow-quarkus_quarkus4_native
      i=`echo "$i" | sed -e 's|_quarkus4||'`
      export QUARKUS4="$QUARKUS4_VERSION"
    fi
    if expr $i : control-center >/dev/null; then
      [ -n "$GITHUB_ACTIONS" ] && isWindows && warn "Control Center cannot be run in GH Windows runners" && return 0
      cd "$tmp"
      if checkoutDemo $i; then
        run validateControlCenter $i
      else
        failed="$failed $i"
      fi
      cd "$pwd"
      continue
    elif expr "$i" : '.*_native$' >/dev/null; then
      ## Build the demo as a GraalVM native image, and test the native executable
      ## Things that only break in native (e.g. missing reflection metadata) pass on the JVM
      if ! isLinux; then
        warn "Native images are only tested in Linux, skipping $i"
        continue
      fi
      if [ -n "$QUARKUS4" ]; then
        installMandrelRuntime "$MANDREL_VERSION" || { runtimeError "$i"; continue; }
      else
        installGraalVMRuntime 25 || { runtimeError "$i"; continue; }
      fi
      i=`echo "$i" | sed -e 's|_native$||'`
      export NATIVE=true
    elif expr "$i" : '.*_jdk' >/dev/null; then
      _jdk=`echo "$i" | sed -e 's|.*_jdk||'`
      i=`echo "$i" | sed -e 's|_jdk.*||'`
      installJDKRuntime "$_jdk" || { runtimeError "$i"; continue; }
    elif [ -n "$JDK" ]; then
      installJDKRuntime "$JDK" || { runtimeError "$i"; continue; }
    fi
    ## Exit soon if the port is busy
    [ -n "$TEST" ] || checkBusyPort "$PORT" || exit 1
    run runDemo "$i" "$tmp"
    if [ -n "$NATIVE" ]; then
      unset NATIVE GRAALVM_HOME
      unsetJavaPath
    fi
    unset QUARKUS4
  done


  cd "$pwd"

  [ -n "$TEST" ] && return

  ## Report success and failed projects
  for i in $success
  do
    bold "🟢 Starter $i built successfully"
  done
  _error=0
  for i in $failed
  do
    files=`echo $tmp/$i/*.out`
    err "🔴 ERROR in $i, check log files: $files"
    _error=1
  done

  printTime $_start
  return $_error
}

## Use $0 --path to see available SW installed in the container
if expr "$*" : '.*--path' >/dev/null; then
  for i in `ls -1d /opt/hostedtoolcache/*/*/x64 2>/dev/null`; do
    [ -d "$i/bin" ] && P="$i/bin:$P" || P="$i:$P"
  done
  echo "export PATH=$P\$PATH"
  exit 0
fi

## compute and check arguments
checkCommands jq curl || exit 1
checkArgs ${@}

## run a function of the libs in current folder and exit (just for testing a function in the lib)
if [ -n "$RUN_FUCTION" ]; then
  log "Running function: $RUN_FUCTION"
  eval $RUN_FUCTION
  error=$?
  [ "$error" = 0 ] && log "OK" || err "Error"
  exit 0
fi

## Clean background processes on exit
trap "doExit" INT TERM EXIT

## run starters/demos

main
