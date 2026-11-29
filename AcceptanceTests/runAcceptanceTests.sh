#!/bin/sh

echo "📴📴📴📴📴📴📴 Acceptance Testing has started 📴📴📴📴📴📴📴"

muterdir="../../../.build/debug"
samplesdir="$(pwd)/AcceptanceTests/samples"

# Muter runs on copies of the projects in `AcceptanceRepositories`, outside the `AcceptanceTests`
# target. In the target, SwiftPM would see the copied projects as resources while they exist, and
# a `swift test` that runs at the same time, such as the regression tests, would fail to build.
workdir="./AcceptanceRepositories"

# Muter writes its logs next to the project it runs on, in `../<project>_muter_logs`.

echo "🧹 Cleaning up from prior acceptance test runs..."
rm -rf ./AcceptanceTests/samples/muter_logs
rm -rf ./AcceptanceTests/samples
rm -rf ./AcceptanceTests/Repositories
rm -rf "$workdir"

mkdir -p ./AcceptanceTests/samples
mkdir -p ./AcceptanceTests/samples/muter_logs

# Leaves out the `_mutated` copies and logs that earlier Muter runs left in `Repositories`. They
# take hundreds of megabytes, and a regression test that runs at the same time writes to them.
mkdir -p "$workdir"
rsync -a --exclude '*_mutated/' --exclude '*_muter_logs/' ./Repositories "$workdir"

echo "🧟‍♂️ Running Muter on an iOS codebase with a test suite..."
cd "$workdir"/Repositories/ExampleApp

echo " > Creating a configuration file..."
"$muterdir"/muter init
cp ./muter.conf.yml "$samplesdir"/created_iOS_config.yml

# xcodebuild boots and stops a simulator that is not running, for each mutant. On a CI machine that
# takes minutes each time, so the simulator boots once, before the first run.
if [ -n "$CI" ]; then
    simulator="$(sed -n 's/.*platform=iOS Simulator,name=//p' ./muter.conf.yml)"
    echo " > Booting the simulator $simulator..."
    udid="$(xcrun simctl list devices available --json | /usr/bin/python3 -c '
import json, re, sys
runtimes = json.load(sys.stdin)["devices"]
version = lambda runtime: [int(number) for number in re.findall(r"\d+", runtime.split("iOS-")[-1])]
found = [(version(runtime), device["udid"]) for runtime, devices in runtimes.items() if "iOS-" in runtime
         for device in devices if device["name"] == sys.argv[1]]
print(max(found)[1])' "$simulator")"
    xcrun simctl bootstatus "$udid" -b > /dev/null
fi

echo " > Running in CLI mode..."
rm -rf ../ExampleApp_muter_logs 2>/dev/null
"$muterdir"/muter --skip-coverage --skip-update-check > "$samplesdir"/muters_output.txt 2>"$samplesdir"/muters_output.stderr.log
echo " > Copying logs..."
cp -R ../ExampleApp_muter_logs/. "$samplesdir"/muter_logs/
rm -rf ../ExampleApp_muter_logs

echo " > Running with coverage"
"$muterdir"/muter --skip-update-check > "$samplesdir"/muters_with_coverage_output.txt 2>"$samplesdir"/muters_with_coverage_output.stderr.log
rm -rf ../ExampleApp_muter_logs

echo " > Running in Xcode mode..."
"$muterdir"/muter --skip-coverage --skip-update-check --format xcode > "$samplesdir"/muters_xcode_output.txt 2>"$samplesdir"/muters_xcode_output.stderr.log
rm -rf ../ExampleApp_muter_logs

echo " > Running with --filesToMutate flag"
"$muterdir"/muter --skip-coverage --skip-update-check --files-to-mutate "/ExampleApp/Module.swift" > "$samplesdir"/muters_files_to_mutate_output.txt 2>"$samplesdir"/muters_files_to_mutate_output.stderr.log
rm -rf ../ExampleApp_muter_logs

echo " > Creating muter's test plan"
"$muterdir"/muter mutate-without-running --skip-update-check > "$samplesdir"/muters_mutate_without_running_output.txt 2>"$samplesdir"/muters_mutate_without_running_output.stderr.log
cp ./muter-mappings.json "$samplesdir"/created_muter-mappings.json
rm -rf ../ExampleApp_muter_logs

echo " > Running with a test plan"
"$muterdir"/muter run-without-mutating --skip-update-check muter-mappings.json > "$samplesdir"/muters_output_with_test_plan.txt
rm -rf ../ExampleApp_muter_logs

rm muter-mappings.json # cleanup the created mutation test run file for the next test run
rm muter.conf.yml # cleanup the created configuration file for the next test run
cd ../..

echo "🧟‍♂️ Initializing Muter on an macOS codebase with a test suite..."
cd ./Repositories/ExampleMacOSApp

echo " > Creating a configuration file..."
"$muterdir"/muter init
cp ./muter.conf.yml "$samplesdir"/created_macOS_config.yml

echo " > Cleaning up after test..."
rm muter.conf.yml # cleanup the created configuration file for the next test run
cd ../..

echo "🧟‍♂️ Running Muter on an empty example codebase..."
cd ./Repositories/EmptyExampleApp

echo " > Running in CLI mode with custom configuration path..."
"$muterdir"/muter --skip-coverage --skip-update-check --configuration "$(pwd)/configuration/muter.conf.yml" > "$samplesdir"/muters_empty_state_output.txt 2>"$samplesdir"/muters_empty_state_output.stderr.log
cd ../..

echo "🧟‍♂️ Running Muter on an example test suite that fails..."
cd ./Repositories/ProjectWithFailures

echo " > Running in CLI mode..."
rm -rf ../ProjectWithFailures_muter_logs 2>/dev/null
"$muterdir"/muter --skip-coverage --skip-update-check > "$samplesdir"/muters_aborted_testing_output.txt 2>"$samplesdir"/muters_aborted_testing_output.stderr.log
rm -rf ../ProjectWithFailures_muter_logs
cd ../..

echo " > Running Muter in a project that times out..."
cd ./Repositories/ProjectWithTimeout

rm -rf ../ProjectWithTimeout_muter_logs 2>/dev/null
"$muterdir"/muter --skip-coverage --skip-update-check > "$samplesdir"/muters_timeout_output.txt 2>"$samplesdir"/muters_timeout_output.stderr.log
rm -rf ../ProjectWithTimeout_muter_logs

cd ../..

echo "Running Muter's help command..."
cd ./Repositories/ExampleApp

echo " > Running help command..."
"$muterdir"/muter help > "$samplesdir"/muters_help_output.txt

echo " > Running init help command..."
"$muterdir"/muter help init > "$samplesdir"/muters_init_help_output.txt

echo " > Running run help command..."
"$muterdir"/muter help run > "$samplesdir"/muters_run_help_output.txt

echo " > Running operators help command..."
"$muterdir"/muter help operator > "$samplesdir"/muters_operator_help_output.txt

echo " > Running all operators command..."
"$muterdir"/muter operator all > "$samplesdir"/muters_operator_all_output.txt

cd ../../..

rm -rf "$workdir"

echo "Running tests..."

swift test --filter 'AcceptanceTests'

exitCode=$?

exit $exitCode

echo "📳📳📳📳📳📳📳 Acceptance Testing has finished 📳📳📳📳📳📳📳"
