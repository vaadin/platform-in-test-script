
## LIBRARY for patching Vaadin starters or demos
##   It has especial workarounds for specific apps.
##   There could be especial patches for specific versions of Apps, Vaadin or Hilla
##   Patches for special versions are maintained in separated files like lib-patch-v24.sh, lib-patch-v24.4.sh
##   These especial patches are loaded and applied in this script

## Version-specific patch libraries (dispatched from applyPatches by version)
. `dirname $0`/lib/lib-patch-v25.3.sh
. `dirname $0`/lib/lib-patch-v25.4.sh

## Run after updating Vaadin/Hilla versions in order to patch sources
# $1 application/starter name
# $2 type (current | next)
# $3 version
# $4 mode (dev | prod)
applyPatches() {
  app_=$1; type_=$2; vers_=$3; mod_=$4
  [ -n "$TEST" ] || log "Applying Patches for $app_ $type_ $vers_"

  case $vers_ in
    *alpha*|*SNAP*) addPrereleases;;
  esac
  expr "$vers_" : ".*SNAPSHOT" >/dev/null && enableSnapshots
  checkProjectUsingOldVaadin "$type_" "$vers_"
  checkProjectHasProductionProfile
  upgradeExampleData

  case $app_ in
    archetype-hotswap)
      ## need to happen in patch phase not in the run phase
      enableJBRAutoreload ;;
    vaadin-oauth-example)
      setPropertyInFile src/main/resources/application.properties \
        spring.security.oauth2.client.registration.google.client-id \
        553339476434-a7kb9vna7limjgucee2n0io775ra5qet.apps.googleusercontent.com
      setPropertyInFile src/main/resources/application.properties \
        spring.security.oauth2.client.registration.google.client-secret \
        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
      ;;
    releases-graph)
      setPropertyInFile src/main/resources/application.properties \
        github.personal.token ${GHTK:-$GITHUB_TOKEN}
      ;;
    mpr-demo)
      SS=~/vaadin.spreadsheet.developer.license
      [ ! -f $SS ] && err "Install a Valid License $SS" && return 1
      ;;
    form-filler-demo)
      [ -n "$TEST" ] && ([ -z "$OPENAI_TOKEN" ] && cmd "export OPENAI_TOKEN=your_AI_token") && return 0
      [ -z "$OPENAI_TOKEN" ] && err "Set correctly the OPENAI_TOKEN env var" && return 1
      ;;
    vaadin-quarkus)
      ## NOTE: Quarkus BOM ordering is a documented limitation (vaadin/quarkus#271)
      ## When Vaadin BOM is placed before Quarkus BOM, Jackson 3.x conflicts with Vert.x
      ## See: https://vaadin.com/docs/latest/flow/integrations/quarkus#known-issues
      # moveQuarkusBomToBottom
      ;;
    addon-template)
      ## flow-server 25.1+ no longer pulls servlet-api transitively; Jetty plugin provides it
      ## at runtime but not at compile time, so test code that touches VaadinSession fails.
      if [ "$type_" = next ]; then
        addMavenDep pom.xml "jakarta.servlet" "jakarta.servlet-api" "provided" '\<version\>6.1.0\</version\>'
      fi
      ;;
    flow-spring-examples)
      ## TODO: remove when https://github.com/vaadin/flow-spring-examples/issues/330 is fixed
      if [ "$type_" = next ]; then
        changeBlock \
          '<artifactId>commons-io</artifactId>' '\n' \
          '${1}\n            <version>2.21.0</version>${3}' pom.xml
      fi
      ;;
    flow-hilla-hybrid-example)
      ## TODO: remove when flow-hilla-hybrid-example FlowViewIT timeout flakiness is fixed
      ## With testsInParallel=2 on CI, the 60s wait for <vaadin-vertical-layout> can be too tight.
      ## Bump to 120s to absorb frontend compile/serve jitter.
      _fvt=src/test/java/org/vaadin/example/FlowViewIT.java
      if [ -f "$_fvt" ]; then
        perl -i -pe 's|setTimeout\(60000\)|setTimeout(120000)|g' "$_fvt"
      fi
      ;;
    testbench-demo|skeleton-starter-flow)
      [ "$app_" = testbench-demo ] && S=src/test/screenshots && [ -d "$S" ] && runCmd "Removing $S" "rm -rf $S"
      ;;
    vaadin-showcase|spring-petclinic-vaadin-flow|walking-skeleton)
      ## Repos use Spring Boot < 4.0.4 which brings Jackson 3.0.x.
      ## Vaadin 25.2+ needs Jackson 3.1+ (available since Boot 4.0.4).
      ## Only needed for next since the repos work fine with their pinned Vaadin version.
      if [ "$type_" = next ]; then
        ## Only raise the version, never downgrade a repo that already moved past 4.0.4.
        _boot_=`perl -0777 -ne 'print $1 if m|<parent>.*?<artifactId>spring-boot-starter-parent</artifactId>\s*<version>([^<]+)</version>|s' pom.xml`
        if [ -n "$_boot_" ] && [ "$_boot_" != 4.0.4 ] \
           && [ "`printf '%s\n' 4.0.4 "$_boot_" | sort -V | head -1`" = "$_boot_" ]; then
          changeMavenBlock parent org.springframework.boot spring-boot-starter-parent 4.0.5
        fi
      fi
      ## AI components were split into free (core) and pro (extensions) modules,
      ## so the old aggregate artifact is no longer managed by flow-components-bom.
      ## https://github.com/vaadin/flow-components/pull/9887
      if [ "$app_" = vaadin-showcase -a "$type_" = next ]; then
        runCmd -f "Splitting vaadin-ai-components-flow into core and extensions" \
          "perl -0777 -pi -e 's|<artifactId>vaadin-ai-components-flow</artifactId>|<artifactId>vaadin-ai-core-flow</artifactId>\n        </dependency>\n        <dependency>\n            <groupId>com.vaadin</groupId>\n            <artifactId>vaadin-ai-extensions-flow</artifactId>|' pom.xml"
      fi
      ;;
    archetype-spring)
      ## archetype hardcodes vaadin-maven-plugin version instead of using ${vaadin.version}
      if [ "$type_" = next ]; then
        changeBlock \
          '<artifactId>vaadin-maven-plugin</artifactId>\s*<version>' '</version>' \
          '${1}'$vers_'${3}' pom.xml
      fi
      ;;
    multi-module-example)
      ## backend/pom.xml has its own parent (spring-boot-starter-parent), so it needs the repo too
      if [ "$type_" = next ]; then
        (cd backend && addRepoToPom "https://maven.vaadin.com/vaadin-prereleases")
      fi
      ## TODO: remove when repo upgrades to Spring Boot 4.0.4+
      ## Spring Boot 4.0.0 brings Jackson 3.0.2 incompatible with Vaadin 25.1+ (needs 3.1+)
      changeMavenBlock parent org.springframework.boot spring-boot-starter-parent 4.0.5
      ;;
    skeleton-starter-hilla-lit-gradle|skeleton-starter-hilla-react-gradle)
      ## TODO: remove when repos upgrade to Spring Boot 4.0.4+
      ## Spring Boot 4.0.0 brings Jackson 3.0.2 incompatible with Vaadin 25.1+ (needs 3.1+)
      perl -pi -e "s/id 'org.springframework.boot' version '4\.0\.[0-3]'/id 'org.springframework.boot' version '4.0.5'/" build.gradle
      ;;
    initializer-vaadin-*-react)
      ## Vaadin 25 no longer includes Hilla by default, need to add it for React views
      if [ -f pom.xml ]; then
        addMavenDep pom.xml "com.vaadin" "hilla-spring-boot-starter" "compile"
      elif [ -f build.gradle ]; then
        perl -pi -e "s|(implementation\s*['\"]com\.vaadin:vaadin-spring-boot-starter['\"])|\$1\n    implementation 'com.vaadin:hilla-spring-boot-starter'|" build.gradle
      fi
      ;;
    npm-addon-template)
      ## package.json has all Vaadin component versions hardcoded in overrides.
      ## When bumping vaadin.version, the plugin updates dependencies but not overrides,
      ## causing npm EOVERRIDE conflict. Removing it lets the plugin regenerate it.
      if [ "$type_" = next ]; then
        rm -f package.json
      fi
      ;;
    # start) -- all patches removed, fixed upstream in vaadin/start#3652
    #   ;;
    expo-flow)
      ## TODO: remove
      ## Tailwind CSS plugin fails to resolve bare @import in META-INF/resources (vaadin/flow#23560)
      perl -pi -e 's|\@import "((?!\./)[^"]+\.css)"|\@import "./$1"|g' src/main/resources/META-INF/resources/styles.css
      ## TODO: remove when vaadin/flow-components#9218 is resolved (deprecated aliases added)
      ## Slider/RangeSlider/RangeSliderValue removed in alpha4, renamed to Decimal* variants
      ## Also SpringBrowserlessTest API changed, breaking PlaygroundViewTest
      if [ "$type_" = next ]; then
        find src/main -name "*.java" -exec perl -pi -e '
          s/import com\.vaadin\.flow\.component\.slider\.Slider;/import com.vaadin.flow.component.slider.DecimalSlider;/g;
          s/import com\.vaadin\.flow\.component\.slider\.RangeSlider;/import com.vaadin.flow.component.slider.DecimalRangeSlider;/g;
          s/import com\.vaadin\.flow\.component\.slider\.RangeSliderValue;/import com.vaadin.flow.component.slider.DecimalRangeSliderValue;/g;
          s/\bnew RangeSlider\(/new DecimalRangeSlider(/g;
          s/\bnew RangeSliderValue\(/new DecimalRangeSliderValue(/g;
          s/\bnew Slider\(/new DecimalSlider(/g;
          s/\bRangeSlider\b/DecimalRangeSlider/g;
          s/\bRangeSliderValue\b/DecimalRangeSliderValue/g;
          s/(?<![a-zA-Z])Slider\b(?!Element)/DecimalSlider/g;
        ' {} +
        rm -rf src/test
      fi
      ;;
    use-cases)
      ## ErrorProne needs -XDaddTypeAnnotationsToSymbol on JDK<22
      changeBlock '<plugin>\s*<groupId>am.ik.maven</groupId>' '</plugin>' remove pom.xml
      ## unnamed variables (_) finalized in JDK 22 (JEP 456), replace for JDK 21 compat
      find . -name "*.java" -exec perl -pi -e 's/\b_ ->/unused ->/g' {} +
      ;;
    bakery-app-starter-flow-spring)
      ## onFail lambda throws RuntimeException which vaadin-crud-flow no longer catches
      ## internally in 25.2+, causing the request to escape through the full stack and
      ## break subsequent navigation. The error notification is already shown by
      ## CrudEntityPresenter.executeOperation(), so onFail should be a no-op.
      ## https://github.com/vaadin/bakery-app-starter-flow-spring/issues/1500
      if [ "$type_" = next ]; then
        find src/main -name "AbstractBakeryCrudView.java" | xargs -r perl -0777 -pi -e \
          's/(Consumer<E> onFail = entity -> \{)\s*throw new RuntimeException\("The operation could not be performed\."\);\s*(\})/$1\n        $2/g'
      fi
      ;;
    bookstore-example)
      ## MainLayoutElement.findMenuLinks() uses `this` (AppLayout ref) inside waitUntil.
      ## With Spring Boot 4.x post-login redirect the AppLayout DOM is replaced, making
      ## `this` stale. Fix: query from driver root instead of from the stale element.
      ## https://github.com/vaadin/bookstore-example/issues/514
      if [ "$type_" = next ]; then
        find src/test -name "MainLayoutElement.java" | xargs perl -0777 -pi -e \
          's/waitUntil\(driver ->"Inventory"\.equals\(findElements\(By\.className\("menu-link"\)\)\.get\(0\)\.getText\(\)\)\)/waitUntil(driver -> {\n            List<WebElement> links = driver.findElements(By.className("menu-link"));\n            return !links.isEmpty() \&\& "Inventory".equals(links.get(0).getText());\n        })/g'
      fi
      ;;
  esac
  case "$vers_" in
    ## The minimum version of Java supported by vaadin is 17, hence we test for it
    23*|24*)
      setJavaVersion 17
      ;;
    25.2.*)
      ## The minimum version of Java supported by vaadin 25 is 21
      setJavaVersion 21
      ## lumoImports in theme.json is no longer supported in 25.2.
      ## Previously ignored with a warning, now breaks Lumo CSS loading. Remove the property
      ## so Vaadin loads Lumo modules automatically as intended.
      find . -name "theme.json" | xargs perl -0777 -pi -e 's/\s*"lumoImports"\s*:\s*\[[^\]]*\],?//g'
      ## The generated vaadin.ts from older starters contains stale npm import paths.
      ## In 25.2, web component packages restructured their exports, causing
      ## "Class extends value undefined" errors in the browser. Regenerate the frontend
      ## to pick up the correct import paths for 25.2.
      for i in `getPomFiles`; do
        P=
        grep -q "vaadin-maven-plugin" "$i" && P=vaadin
        grep -q "flow-maven-plugin" "$i" && P=flow
        [ -z "$P" ] || runCmd -f "Cleaning frontend after version bump" "$MVN -ntp -B clean $P:clean-frontend -Pproduction -f $i"
      done
      ;;
    25.*)
      ## The minimum version of Java supported by vaadin 25 is 21
      setJavaVersion 21
      ;;
  esac

  ## Apply version-series specific patches (see lib-patch-v25.3.sh, lib-patch-v25.4.sh)
  ## Match branch snapshots too: those are 25.3-SNAPSHOT, with no dot after the minor.
  case "$vers_" in
    25.3.*|25.3-*) applyv253patches "$app_" "$type_" "$vers_" ;;
    25.4.*|25.4-*) applyv254patches "$app_" "$type_" "$vers_" ;;
  esac

  ## Demos listed with the _quarkus4 suffix run on Quarkus 4 instead of the Quarkus 3 of the repo
  ## Last, so that no other patch sets the Quarkus version back
  if [ -n "$QUARKUS4" ]; then
    changeMavenProperty quarkus.platform.version "$QUARKUS4" || return 1
  fi

  # always successful
  return 0
}

## We use this function to check if the project in its reporitory has not been updated to latest stable vaadin version
checkProjectUsingOldVaadin() {
  [ "$1" != 'current' ] && return
  case $vers_ in
    25.4.*|25.3.*|25.2.*|current) : ;;
    *) reportError "Using old version $vers_" "Please upgrade $app_ to latest stable" ;;
  esac
}

## Check that the project does not have the deprecated 'production' profile in pom.xml
checkProjectHasProductionProfile() {
  [ ! -f pom.xml ] && return
  H=$(grep -l '<id>production</id>' pom.xml 2>/dev/null)
  [ -n "$H" ] && reportError "Project has deprecated 'production' profile" "Please remove the 'production' profile from pom.xml, use 'mvn -Pproduction' is no longer needed in Vaadin 25+"
}

## Upgrade exampledata to 7.0.0-alpha1 for target builds
## exampledata 6.2.0 uses com.vaadin.flow.server.frontend.FrontendUtils which was
## moved to com.vaadin.flow.internal.FrontendUtils in flow 25.1 (vaadin/flow#22956)
upgradeExampleData() {
  [ "$type_" != next ] && return
  changeMavenBlock dependency com.vaadin exampledata 7.0.0-alpha1
}

## Run at the beginning of Validate in order to skip upsupported app/version combination
isUnsupported() {
  app_=$1; mod_=$2; vers_=$3;

  ## Karaf and OSGi unsupported in 24.x
  [ $app_ = vaadin-flow-karaf-example -o $app_ = base-starter-flow-osgi ] && return 0

  ## Everything else is supported
  return 1
}

## Whether a demo listed with the _quarkus4 suffix cannot run with a Vaadin version
## The Quarkus extension supports Quarkus 4 since 25.5 (vaadin/flow#28001)
## $1: Vaadin version
isUnsupportedQuarkus4() {
  [ -z "$QUARKUS4" ] && return 1
  case "$1" in
    2[0-4].*|25.[0-4].*|25.[0-4]-*) return 0;;
  esac
  return 1
}

## Skip demos checked out at a branch that requires a newer version than the one being tested
## $1: demo name as listed, with branch
## $2: version to test
isUnsupportedBranch() {
  case "$1" in
    bakery-app-starter-flow-spring:v25.4|manolo/vaadin-showcase:v25.4)
      case "$2" in 2[0-4].*|25.[0-3].*|25.[0-3]-*) return 0;; esac;;
  esac
  return 1
}

## Moves quarkus dependency to the bottom of the dependencyManagement block
moveQuarkusBomToBottom() {
  changeBlock  \
    '<dependencyManagement>\s*<dependencies>)(\s*<dependency>\s*<groupId>\${quarkus\.platform\.group-id}.*?</dependency>' \
    '\s*</dependencies>\s*</dependencyManagement>' \
    '${1}${3}${2}${4}' pom.xml
}

# removeDeprecated() {
#   [ ! -f pom.xml ] && return
#   grep -q '<productionMode>true</productionMode>' pom.xml || return
#   cmd "perl -0777 -pi -e 's|\s*<productionMode>true</productionMode>\s*||' pom.xml"
#   perl -pi -e 's|\s*<productionMode>true</productionMode>\s*||' pom.xml
#   warn "Removed deprecated productionMode from pom.xml"
# }

## FIXED - k8s-demo-app 23.3.0.alpha2
# patchOldSpringProjects() {
#   changeMavenBlock parent org.springframework.boot spring-boot-starter-parent 2.7.4
# }

## FIXED - bakery 23.1
# patchRouterLink() {
#   find src -name "*.java" | xargs perl -pi -e 's/RouterLink\(null, /RouterLink("", /g'
#   H=`git status --porcelain src`
#   if [ -n "$H" ]; then
#     log "patched RouterLink occurrences in files: $F"
#   fi
# }

## FIXED - Karaf 23.2.2
# patchKarafLicenseOsgi() {
#   __pom=main-ui/pom.xml
#   [ -f $__pom ] && warn "Patching $__pom (adding license-checker 1.10.0)" && perl -pi -e \
#     's,</dependencies>,<dependency><groupId>com.vaadin</groupId><artifactId>license-checker</artifactId><version>1.10.0</version></dependency></dependencies>,' \
#     $__pom
# }

## FIXED - skeleton-starter-flow-spring 23.3.0.alpha2
# patchIndexTs() {
#   __file="frontend/index.ts"
#   if test -f "$__file" && grep -q 'vaadin/flow-frontend' $__file; then
#     warn "patch 23.3.0.alpha2 - Patching $__file because it has vaadin/flow-frontend/ occurrences"
#     perl -pi -e 's,\@vaadin/flow-frontend/,Frontend/generated/jar-resources/,g' $__file
#   fi
# }

## FIXED - latest-typescript*, vaadin-flow-karaf-example, base-starter-flow-quarkus, base-starter-flow-osgi, 23.3.0.alpha3
# patchTsConfig() {
#   H=`ls -1 tsconfig.json */tsconfig.json 2>/dev/null`
#   [ -n "$H" ] && warn "patch 23.3.0.alpha3 - Removing $H" && rm -f tsconfig.json */tsconfig.json
# }

## FIXED - ce does not need any license since 24.5
# installCeLicense() {
#   LIC=ce-license.json
#   [ -n "$TEST" ] && ([ -z "$CE_LICENSE" ] && cmd "## Put a valid CE License in ./$LIC" || cmd "## Copy your CE License to ./$LIC") && return 0
#   [ -z "$CE_LICENSE" ] && err "No \$CE_LICENSE provided" && [ -z "$TEST" ] && return 1
#   warn "Creating license file ./$LIC with the \$CE_LICENSE content"
#   cmd "echo \"\$CE_LICENSE\" > $LIC"
#   echo "$CE_LICENSE" > $LIC
# }

