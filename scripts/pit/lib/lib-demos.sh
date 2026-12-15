## LIBRARY for testing demos that exist in github

. `dirname $0`/lib/lib-validate.sh
. `dirname $0`/lib/lib-patch.sh

## Check demo branches for a given version
## It verifies that demos have the expected branch (v25, v25.0, etc.) and correct Vaadin version
## $1: version to check (e.g., 25.0.0, 25.1.0)
checkDemoBranches() {
  local version="$1"
  [ -z "$version" -o "$version" = "current" ] && err "Please provide a version with --version=X.Y.Z" && return 1

  # Extract major and minor versions
  local major=$(echo "$version" | cut -d. -f1)
  local minor=$(echo "$version" | cut -d. -f2)

  # Branch candidates to check: v25.0, v25
  local branch_candidates="v${major}.${minor} v${major}"

  bold "Checking demo branches for version $version"
  bold "Branch candidates: $branch_candidates"
  printnl

  local demos_list
  [ -n "$STARTERS" ] && demos_list=$(echo "$STARTERS" | tr ',' '\n') || demos_list="$DEMOS"

  for demo in $demos_list; do
    [ -z "$demo" ] && continue
    checkDemoBranch "$demo" "$version" "$branch_candidates"
  done
}

## Check a single demo's branch and version
## $1: demo name (e.g., skeleton-starter-flow, expo-flow:v25)
## $2: expected version (e.g., 25.0.0)
## $3: branch candidates (e.g., "v25.0 v25")
checkDemoBranch() {
  local demo="$1"
  local expected_version="$2"
  local branch_candidates="$3"

  local repo=$(getGitRepo "$demo")
  local explicit_branch=$(echo "$demo" | grep ':' | cut -d: -f2)
  local demo_name=$(getGitDemo "$demo")

  # Build git URL with token if available
  local token="${GHTK:-$GITHUB_TOKEN}"
  local git_url="https://github.com/${repo}.git"
  [ -n "$token" ] && git_url="https://${token}@github.com/${repo}.git"

  # Get the default branch of the repo
  local default_branch=$(git ls-remote --symref "$git_url" HEAD 2>/dev/null | grep 'ref:' | sed 's|.*refs/heads/||' | awk '{print $1}')
  [ -z "$default_branch" ] && default_branch="main"

  # If demo has explicit branch in its definition (e.g., expo-flow:v25)
  if [ -n "$explicit_branch" ]; then
    checkBranchVersion "$repo" "$explicit_branch" "$expected_version" "$demo_name" "$default_branch"
    return
  fi

  # Try branch candidates in order
  local found_branch=""
  for branch in $branch_candidates; do
    if git ls-remote --heads "$git_url" "$branch" 2>/dev/null | grep -q "refs/heads/$branch"; then
      found_branch="$branch"
      break
    fi
  done

  if [ -z "$found_branch" ]; then
    # No version branch found, check default branch
    warn "$demo_name: No branch found ($branch_candidates), using default: $default_branch"
    checkBranchVersion "$repo" "$default_branch" "$expected_version" "$demo_name" "$default_branch"
  else
    checkBranchVersion "$repo" "$found_branch" "$expected_version" "$demo_name" "$default_branch"
  fi
}

## Check if a branch has the expected Vaadin version
## $1: repo (e.g., vaadin/skeleton-starter-flow)
## $2: branch
## $3: expected version
## $4: demo name for display
## $5: default branch of the repo
checkBranchVersion() {
  local repo="$1"
  local branch="$2"
  local expected_version="$3"
  local demo_name="$4"
  local default_branch="$5"

  # Build curl auth header if token available
  local token="${GHTK:-$GITHUB_TOKEN}"
  local auth_header=""
  [ -n "$token" ] && auth_header="-H \"Authorization: token ${token}\""

  # Get pom.xml from the branch
  local pom_url="https://raw.githubusercontent.com/${repo}/${branch}/pom.xml"
  local pom_content=$(eval curl -s -f $auth_header "$pom_url" 2>/dev/null)

  if [ -z "$pom_content" ]; then
    # Try build.gradle for gradle projects
    local gradle_url="https://raw.githubusercontent.com/${repo}/${branch}/gradle.properties"
    local gradle_content=$(eval curl -s -f $auth_header "$gradle_url" 2>/dev/null)

    if [ -z "$gradle_content" ]; then
      warn "$demo_name [$branch]: Cannot fetch build file"
      return 1
    fi

    # Extract version from gradle.properties
    local actual_version=$(echo "$gradle_content" | grep -E '^vaadinVersion=' | cut -d= -f2)
    [ -z "$actual_version" ] && actual_version=$(echo "$gradle_content" | grep -E '^hillaVersion=' | cut -d= -f2)

    compareVersions "$demo_name" "$branch" "$expected_version" "$actual_version" "$default_branch"
    return
  fi

  # Extract vaadin.version from pom.xml
  local actual_version=$(echo "$pom_content" | grep '<vaadin.version>' | sed 's|.*<vaadin.version>\([^<]*\)</vaadin.version>.*|\1|')
  [ -z "$actual_version" ] && actual_version=$(echo "$pom_content" | grep '<hilla.version>' | sed 's|.*<hilla.version>\([^<]*\)</hilla.version>.*|\1|')

  # If not found, try submodules (for multi-module projects)
  if [ -z "$actual_version" ]; then
    for submodule in vaadin-app app ui frontend; do
      local sub_pom_url="https://raw.githubusercontent.com/${repo}/${branch}/${submodule}/pom.xml"
      local sub_pom_content=$(eval curl -s -f $auth_header "$sub_pom_url" 2>/dev/null)
      if [ -n "$sub_pom_content" ]; then
        actual_version=$(echo "$sub_pom_content" | grep '<vaadin.version>' | sed 's|.*<vaadin.version>\([^<]*\)</vaadin.version>.*|\1|')
        [ -z "$actual_version" ] && actual_version=$(echo "$sub_pom_content" | grep '<hilla.version>' | sed 's|.*<hilla.version>\([^<]*\)</hilla.version>.*|\1|')
        [ -n "$actual_version" ] && break
      fi
    done
  fi

  compareVersions "$demo_name" "$branch" "$expected_version" "$actual_version" "$default_branch"
}

## Compare and display version status
## $1: demo name
## $2: branch
## $3: expected version
## $4: actual version
## $5: default branch of the repo
compareVersions() {
  local demo_name="$1"
  local branch="$2"
  local expected="$3"
  local actual="$4"
  local default_branch="$5"

  local branch_info="$branch"
  [ -n "$default_branch" ] && [ "$branch" != "$default_branch" ] && branch_info="$branch (default: $default_branch)"

  if [ -z "$actual" ]; then
    warn "$demo_name [$branch_info]: Version not found in build file"
  elif [ "$actual" = "$expected" ]; then
    log "$demo_name [$branch_info]: OK ($actual)"
  else
    err "$demo_name [$branch_info]: MISMATCH - expected $expected, found $actual"
  fi
}

## Checkout a branch of a vaadin repository in github
## Clone or update a demo repository from GitHub
## Adds GITHUB_TOKEN or GHTK environment variable to the URL for authentication
## $1: demo name in the format 'repo[:branch][/folder]'
##     e.g., 'skeleton-starter-flow', 'expo-flow:v25', 'platform/some/folder'
checkoutDemo() {
  local demo branch folder workdir repo base gitUrl quiet
  demo=`getGitDemo $1`
  branch=`getGitBranch $1`
  folder=`getGitFolder $1`
  workdir="$demo$folder"
  repo=`getGitRepo $1`
  base="https://github.com/"
  grep -q '^github' ~/.ssh/known_hosts 2>/dev/null && base="git@github.com:"

  validateToken $repo && base=`echo "$base" | sed -e 's|\(https://\)|\\1'$GHTK'@|'`
  gitUrl="${base}${repo}.git"
  [ -z "$VERBOSE" -o -n "$TEST" ] && quiet="-q"
  if [ -z "$OFFLINE" -o ! -d "$workdir" ]
  then
    [ ! -d "$demo" ] || runCmd -qf "Removing preexisting folder $demo" "rm -rf $demo" || return 1
    runCmd -f "Cloning repository $repo" "git clone $quiet $gitUrl" || return 1
    cmd "cd $workdir"; cd "$workdir" || return 1
    log "Default branch: $(git rev-parse --abbrev-ref HEAD)"
  else
    cmd "cd $workdir"; cd "$workdir" || return 1
    runCmd -f "Reseting local changes in $repo" "git reset $quiet --hard HEAD" || return 1
    runCmd -f "Deleting preexisting .out files" "rm -rf *.out"
  fi
  [ -z "$branch" ] || runCmd -f "Selecting branch: $branch" "git checkout $quiet $branch"
}
## Extract the GitHub repository path from demo name
## $1: demo name (e.g., 'skeleton-starter-flow' or 'vaadin/expo-flow')
## Returns: full repo path (e.g., 'vaadin/skeleton-starter-flow' or 'vaadin/expo-flow')
getGitRepo() {
  local repo
  repo=`echo $1 | cut -d : -f1`
  case $repo in
    */*) echo $repo | cut -d / -f1,2 ;;
    *) echo "vaadin/"`echo $repo` ;;
  esac
}
## Extract the branch name from demo name if specified
## $1: demo name (e.g., 'skeleton-starter-flow:v25')
## Returns: branch name (e.g., 'v25') or empty if not specified
getGitBranch() {
  case $1 in
    *:*) echo echo $1 | cut -d ":" -f2 ;;
  esac
}
## Extract the folder path from demo name if specified
## $1: demo name (e.g., 'vaadin/platform/demos/demo-flow')
## Returns: folder path (e.g., '/demos/demo-flow') or empty if not specified
getGitFolder() {
  local repo
  repo=`echo $1 | cut -d : -f1`
  case $repo in
    */*/*) echo "/"`echo $repo | cut -d / -f3` ;;
  esac
}
## Extract the demo name (repository name) from full path
## $1: demo name (e.g., 'vaadin/skeleton-starter-flow' or 'skeleton-starter-flow')
## Returns: just the demo name (e.g., 'skeleton-starter-flow')
getGitDemo() {
  local repo
  repo=`echo $1 | cut -d : -f1`
  case $repo in
    */*) echo $repo | cut -d / -f2 ;;
    *)   echo "$repo" ;;
  esac
}

## Get install command for development mode
## $1: demo name
## Returns: Maven or Gradle clean command with appropriate options
getInstallCmdDev() {
  case $1 in
    *-gradle) echo "$GRADLE clean" ;;
    multi-module-example) echo "$MVN -ntp -B clean install -DskipTests $PNPM";;
    use-cases) echo "$MVN -ntp -B clean install -DskipTests -pl signals -am $PNPM";;
    start) echo "rm -rf package-lock.json node_modules target frontend/generated; $MVN -ntp -B clean";;
    *) echo "$MVN -ntp -B clean $PNPM";;
  esac
}
## Get install command for production mode
## $1: demo name
## Returns: Maven or Gradle production build command with tests/options
getInstallCmdPrd() {
  local H E W
  H="$MVN -ntp -B clean install -Pproduction"
  if find src/test -name "*IT.java" -o -name "*spec.ts" 2>/dev/null | grep -q .
  then
    H="$H -Pit -Dcom.vaadin.testbench.Parameters.testsInParallel=2"
    isHeadless && H="$H -Dcom.vaadin.testbench.Parameters.headless=true -Dheadless" || H="$H -Dtest.headless=false" #for addon-template flow-hilla-hybrid-example
  fi

  [ -n "$SKIPTESTS" ] && E="-DskipTests"
  [ -z "$MAVEN_ARGS" ] &&  E="$E -Dmaven.test.redirectTestOutputToFile=true"

  ## Native image builds (demo listed with the _native suffix), the PW test checks the executable
  if [ -n "$NATIVE" ]; then
    case $1 in
      *-quarkus) echo "$MVN -ntp -B clean package -Dnative -DskipTests $PNPM -Dquarkus.analytics.disabled=true";;
      *) echo "$MVN -ntp -B clean package -Pnative native:compile -DskipTests $PNPM";;
    esac
    return
  fi

  case $1 in
    base-starter-gradle)
      echo "$GRADLE clean build -Pvaadin.productionMode && curl -sf -o build/libs/jetty-ee10-runner.jar https://repo1.maven.org/maven2/org/eclipse/jetty/ee10/jetty-ee10-runner/12.0.34/jetty-ee10-runner-12.0.34.jar";;
    *-gradle)
      expr "$_version" : '2\.' >/dev/null && H="-hilla.productionMode" || H="-Pvaadin.productionMode"
      echo "$GRADLE clean build $H $PNPM";;
    *-quarkus) echo "$MVN -ntp -B clean package -Pproduction $E $PNPM -Dquarkus.analytics.disabled=true";;
    mpr-demo|spreadsheet-demo) echo "$MVN -ntp -B clean";;
    start) echo "$MVN -ntp -B install -Dmaven.test.skip -Pci" ;;
    skeleton-starter-flow-cdi) W=""; [ -n "$WILDFLY_HOME" ] && W="-Djboss-as.home=$WILDFLY_HOME"; echo "$H $E $W $PNPM";;
    use-cases) echo "$H -pl signals -am $PNPM";;
    form-filler-demo) echo "$H $E $PNPM -DOPENAI_TOKEN=$OPENAI_TOKEN";;
    testbench-demo) echo "$H $E $PNPM";;
    *) echo "$H $PNPM";;
  esac
}
## Get command for running the project in development mode after install
## $1: demo name
## $2: port number
## Returns: Maven, Gradle, or direct Java run command
getRunCmdDev() {
  local _P W
  _P="-Dserver.port=$2"
  case $1 in
    vaadin-flow-karaf-example) echo "$MVN -ntp -B -pl main-ui install -Prun $PNPM";;
    *-quarkus) echo "$MVN -ntp -B $PNPM -Dquarkus.analytics.disabled=true -Dquarkus.http.port=$2";;
    base-starter-flow-osgi) echo "java $_P -jar app/target/app.jar";;
    skeleton-starter-flow-cdi) W=""; [ -n "$WILDFLY_HOME" ] && W="-Djboss-as.home=$WILDFLY_HOME"; echo "$MVN -ntp -B wildfly:run $W $PNPM -Djboss.http.port=$2";;
    base-starter-gradle) echo "$GRADLE -Djetty.http.port=$2 jettyStart";; # should be appRun but reads from stdin and fails
    *-gradle) echo "$GRADLE bootRun --args='--server.port=$2'";;
    mpr-demo|testbench-demo) echo "$MVN -ntp -B -Djetty.http.port=$2 jetty:run $PNPM";;
    multi-module-example) echo "$MVN -ntp -B spring-boot:run -pl vaadin-app -Dspring-boot.run.arguments=--server.port=$2";;
    use-cases) echo "$MVN -ntp -B spring-boot:run -pl signals -Dspring-boot.run.arguments=--server.port=$2";;
    spring-petclinic-vaadin-flow|gs-crud-with-vaadin|ai-integrations-demo) echo "$MVN -ntp -B spring-boot:run -Dspring-boot.run.arguments=--server.port=$2";;
    form-filler-demo) echo "$MVN -ntp -B $PNPM -DOPENAI_TOKEN=$OPENAI_TOKEN $_P";;
    *) echo "$MVN -ntp -B $PNPM $_P";;
  esac
}
## Get command for running the project in production mode after install
## $1: demo name
## $2: port number
## Returns: Java JAR execution command with appropriate server options
getRunCmdPrd() {
  local _P W H i
  _P="-Dserver.port=$2"
  if [ -n "$NATIVE" ]; then
    case $1 in
      *-quarkus) echo "./target/$1-*-runner -Dquarkus.http.port=$2";;
      *) echo "./target/$1 --server.port=$2";;
    esac
    return
  fi
  case $1 in
    base-starter-gradle) echo "java -jar build/libs/jetty-ee10-runner.jar --port $2 build/libs/base-starter-gradle.war";;
    *-spring-gradle|*hilla*gradle) echo "java $_P -jar ./build/libs/*-gradle.jar";;
    *-gradle) echo "$GRADLE -Pvaadin.productionMode -Djetty.http.port=$2 jettyStartWar";;
    *hilla*|k8s-demo-app|skeleton-starter-flow-spring|bakery-app-starter-flow-spring|vaadin-form-example|flow-spring-examples|vaadin-oauth-example) echo "java $_P -jar target/*.jar";;
    base-starter-flow-quarkus) echo "java -Dquarkus.http.port=$2 -jar target/quarkus-app/quarkus-run.jar";;
    skeleton-starter-flow-cdi) W=""; [ -n "$WILDFLY_HOME" ] && W="-Djboss-as.home=$WILDFLY_HOME"; echo "$MVN -ntp -B wildfly:run -Pproduction $W $PNPM -Djboss.http.port=$2";;
    mpr-demo|spreadsheet-demo|layout-examples|skeleton-starter-flow|business-app-starter-flow|bookstore-example|testbench-demo) echo "$MVN -ntp -Pproduction -B -Djetty.http.port=$2 jetty:run-war $PNPM";;
    *addon-template|addon-starter-flow) echo "$MVN -ntp -Pproduction -B -Djetty.http.port=$2 jetty:run";;
    multi-module-example) echo "java $_P -jar vaadin-app/target/*.jar";;
    use-cases) echo "java $_P -jar signals/target/*.jar";;
    ce-demo) echo "java -Dvaadin.ce.dataDir=. $_P -jar target/*.jar";;
    start)
      H=""
      for i in api code file parser tree util ; do
        H="$H --add-exports=jdk.compiler/com.sun.tools.javac.$i=ALL-UNNAMED"
      done
      echo "java $H $_P -jar target/*.jar";;
    form-filler-demo) echo "java -DOPENAI_TOKEN=$OPENAI_TOKEN $_P -jar target/*.jar";;
    *) echo "java $_P -jar target/*.jar" ;;
  esac
}
## Get ready message pattern to wait for when running in development mode
## $1: demo name
## Returns: regex pattern to match in server logs (e.g., 'Started.*Application|Vaadin is running')
getReadyMessageDev() {
  case $1 in
    base-starter-flow-osgi) echo "HTTP:";;
    skeleton-starter-flow-cdi) echo "Vaadin is running in DEVELOPMENT mode|Registered web context";;
    skeleton-starter-flow-spring|bakery-app-starter-flow-spring) echo "Started Application";;
    base-starter-flow-quarkus) echo "Listening on:";;
    vaadin-flow-karaf-example) echo "Artifact deployed";;
    spreadsheet-demo|layout-examples) echo "Started ServerConnector";;
    mpr-demo) echo "Vaadin is running in DEBUG MODE";;
    start) echo "Application running at http:";;
    *-gradle|flow-spring-examples) echo "Tomcat started|started and listening";;
    *) echo "Frontend compiled successfully|Started .*Application|Started Server|Started oejs.Server";;
  esac
}
## Get ready message pattern to wait for when running in production mode
## $1: demo name
## Returns: regex pattern to match in server logs (e.g., 'Started.*Application|Started ServerConnector')
getReadyMessagePrd() {
  case $1 in
    skeleton-starter-flow-spring|k8s-demo-app) echo "Vaadin is running in production mode";;
    base-starter-flow-quarkus|bakery-app-starter-flow-quarkus) echo "Listening on: http://0.0.0.0:";;
    skeleton-starter-flow-cdi) echo "Registered web contex|Registered web context";;
    mpr-demo|spreadsheet-demo) echo "Started ServerConnector";;
    base-starter-gradle) echo "Vaadin is running in production mode";;
    *-gradle) echo "Tomcat started|started and listening";;
    client-server-addon-template) echo 'Started ServerConnector|Started oejs.Server';;
    bakery*|hilla-*-tutorial|start) echo "Started .*Application|Started Server";;
    *) getReadyMessageDev $1;;
  esac
}
## Check whether a demo can be run in production mode
## Some demos only work in dev mode (e.g., MPR demos)
## $1: demo name
## Returns: 0 if production is supported, 1 otherwise
hasProduction() {
  [ -n "$NOPROD" ] && return 1
  case $1 in
    base-starter-flow-osgi|vaadin-flow-karaf-example) return 1;;
    *) return 0;
  esac
}
## Check whether a demo can be run in development mode
## Most demos support dev mode
## $1: demo name
## Returns: 0 if dev mode is supported, 1 otherwise
hasDev() {
  ## A native image is a production build, there is no dev mode
  test -z "$NODEV" -a -z "$NATIVE"
}

## Get the default port used in each demo
getPort() {
  case $1 in
    vaadin-flow-karaf-example) echo "8181";;
    *) echo "8080";;
  esac
}
## Get SIDE test file
## $1: demo name without branch
## $2: demo name as listed, with branch (optional)
getTest() {
  case "$2" in
    bakery-app-starter-flow-spring:v25.4) echo "bakery-v25.4.js"; return;;
  esac
  ## On the JVM the bakery is tested by its own ITs during the build,
  ## a native build skips them, so the executable is tested with PW
  if [ -n "$NATIVE" ]; then
    case $1 in
      bakery-app-starter-flow-*) echo "bakery-native.js"; return;;
    esac
  fi
  case $1 in
    bakery-app-starter-flow-spring);;
    mpr-demo) echo "mpr-demo.js";;
    spreadsheet-demo) echo "spreadsheet-demo.js";;
    k8s-demo-app) echo "k8s-demo.js";;
    releases-graph) echo "releases.js";;
    cookbook|walking-skeleton*|business-app-starter-flow|*hilla*|spring-petclinic-vaadin-flow|gs-crud-with-vaadin|vaadin-form-example|vaadin-rest-example|vaadin-localization-example|vaadin-database-example|layout-examples|flow-quickstart-tutorial|flow-spring-examples|flow-crm-tutorial|layout-examples|flow-quickstart-tutorial|vaadin-oauth-example|designer-tutorial|*addon-template|addon-starter-flow|testbench-demo) echo "noop.js";;
    start) echo "start-wizard.js";;
    vaadin-oauth-example) echo "oauth.js";;
    bookstore-example) echo "bookstore.js";;
    form-filler-demo) echo "ai.js";;
    expo-flow) echo "expo-flow.js";;
    vaadin-showcase) echo "vaadin-showcase.js";;
    use-cases) echo "use-cases.js";;
    ai-integrations-demo) echo "ai-integrations-demo.js";;
    *) echo "hello.js";;
  esac
}

## Change version in build files
## $1: name of the demo
## $2: version to set
setDemoVersion() {
  [ -z "$2" ] && return 1
  case "$1" in
    base-starter-flow-quarkus|mpr-demo)
       if setVersion vaadin.version "$2"; then
        setFlowVersion "$2"
        [ "$1" = mpr-demo ] && setMprVersion "$2"
        return 0
       else
        return 1
       fi
       ;;
    use-cases)
       ## The repo imports flow-bom and flow-components-bom *before* vaadin-bom, so those
       ## BOMs, not vaadin.version, decide the flow/flow-components versions. Bumping only
       ## vaadin.version leaves Flow on the old line (e.g. flow-server 25.2-SNAPSHOT with
       ## vaadin 25.3.x), which breaks compilation. The three properties must move together.
       ## Reading the current version needs care too: the observability module pins its own
       ## newer versions and sorts before the root pom in getPomFiles, so the baseline has
       ## to be read from the root pom.xml.
       if [ "$2" = current ]; then
         git checkout -q .
         getCurrProperty vaadin.version pom.xml
         return 1
       fi
       ## flow is not released in lockstep with the platform (platform 25.3.0-alpha7 ships
       ## flow 25.3.0-alpha6, platform 25.2.4 ships flow 25.2.5), so flow.version has to be
       ## resolved from the platform's versions.json. flow-components is usually '{{version}}'
       ## there, i.e. the platform version, but it can be pinned too (platform 25.4.0-rc6
       ## ships flow-components 25.4.0), so it is resolved the same way, falling back to the
       ## platform version when versions.json says '{{version}}'.
       ## SNAPSHOT lines have no versions.json to read, but flow publishes the same
       ## coordinate (25.3-SNAPSHOT), so the platform version is used as is.
       if setVersion vaadin.version "$2"; then
         case "$2" in
           *SNAPSHOT) __flow="$2"; __fc="$2";;
           *) __flow=`getVersionFromPlatform "$2" flow`
              [ -z "$__flow" ] && warn "Cannot resolve flow version for $2 from versions.json, using $2" && __flow="$2"
              __fc=`getVersionFromPlatform "$2" flow-components`
              case "$__fc" in ""|*"{{"*) __fc="$2";; esac
              ;;
         esac
         setVersion flow.version "$__flow" false
         setVersion flow-components.version "$__fc" false
         return 0
       else
         return 1
       fi
       ;;
    *)
      __prop=`computeProp $1`
      __vers=`computeVersion "$__prop" $2`
      if expr "$1" : ".*gradle" >/dev/null
      then
        setGradleVersion $__prop $__vers
      else
        setVersion $__prop $__vers
      fi
      ;;
  esac
}

## Run a Demo project by following the next steps
# 0. compute variables and make preparations
# 1. checkout the project from github (if not in offline)
#    then compute other properties based in the sources
# 2. apply patches to the project for the dev-mode if needed
# 3. run validations in the current version to check that it's not broken
# 4. run validations for the current version in prod-mode (if project can be run in prod and dev)
# 5. increase version to the version used for PiT (if version given)
# 6. run validations for the new version in dev-mode
# 7. run validations for the new version in prod-mode (if project can be run in prod and dev)
runDemo() {
  MVN=mvn
  GRADLE=gradle
  _demo=`getGitDemo $1`
  _tmp="$2"
  _port="$3"
  _version="$4"

  cd "$_tmp" || return 1

  _dir="$_tmp/$_demo"

  # 1
  checkoutDemo $1 || return 1

  computeMvn
  computeGradle

  printVersions || return 1

  [ -z "$_port" ] && _port=`getPort $_demo`
  _installCmdDev=`getInstallCmdDev $_demo`
  _installCmdPrd=`getInstallCmdPrd $_demo $_version`
  _runCmdDev=`getRunCmdDev $_demo $_port`
  _runCmdPrd=`getRunCmdPrd $_demo $_port`
  _readyDev=`getReadyMessageDev $_demo`
  _readyPrd=`getReadyMessagePrd $_demo`
  _test=`getTest $_demo $1`

  if [ -z "$NOCURRENT" ]
  then
    bold -n ">>> PiT current $_demo"
    _current=`setDemoVersion $_demo current`
    [ -z "$_current" ] && reportError "Cannot get current version for $_demo"
    if isUnsupportedQuarkus4 "$_current"; then
      warn "Skipping PiT current $_demo on Quarkus $QUARKUS4 because it needs Vaadin 25.5 or newer, current is $_current"
    else
      # 2
      applyPatches "$_demo" current "$_current" dev || return 1
      if hasDev $_demo; then
        # 3
        runValidations dev "$_current" "$_demo" "$_port" "$_installCmdDev" "$_runCmdDev" "$_readyDev" "$_test" || return 1
      fi
      if hasProduction $_demo; then
        # 4
        runValidations prod "$_current" "$_demo" "$_port" "$_installCmdPrd" "$_runCmdPrd" "$_readyPrd" "$_test" || return 1
      fi
    fi
  fi
  # 5
  if isUnsupportedQuarkus4 "$_version"; then
    warn "Skipping PiT next $_demo on Quarkus $QUARKUS4 because it needs Vaadin 25.5 or newer, next is $_version"
  elif isUnsupportedBranch $1 $_version; then
    warn "Skipping PiT next $1 because its branch needs a newer version than $_version"
  elif setDemoVersion $_demo $_version >/dev/null
  then
    bold -n ">>> PiT next $_demo"
    applyPatches "$_demo" next "$_version" prod || return 1
    if hasDev $_demo; then
      # 6
      runValidations dev "$_version" "$_demo" "$_port" "$_installCmdDev" "$_runCmdDev" "$_readyDev" "$_test" || return 1
    fi
    if hasProduction $_demo; then
      # 7
      runValidations prod "$_version" "$_demo" "$_port" "$_installCmdPrd" "$_runCmdPrd" "$_readyPrd" "$_test" || return 1
    fi
  fi
}
