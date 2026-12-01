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

# `muter init` picks a simulator from the devices of the machine. It can pick one that xcodebuild cannot
# use, and then each run waits a minute and fails. So the runs use the simulator in ACCEPTANCE_SIMULATOR,
# which CI sets. Without it, the script uses its own simulator, "Muter Acceptance": an iPhone with the
# newest iOS runtime. It creates the simulator once and keeps it for the next runs. It boots the
# simulator first, so that xcodebuild does not start it during a mutant's test run.
if [ -z "$ACCEPTANCE_SIMULATOR" ]; then
    ACCEPTANCE_SIMULATOR="$(sh "$samplesdir"/../acceptanceSimulator.sh)"
    if [ -n "$ACCEPTANCE_SIMULATOR" ] && [ "$(xcrun simctl list devices | grep -c "$ACCEPTANCE_SIMULATOR) (Booted)")" = 0 ]; then
        shutdownSimulator="$ACCEPTANCE_SIMULATOR"
    fi
fi
if [ -n "$ACCEPTANCE_SIMULATOR" ]; then
    echo " > Waiting for the simulator $ACCEPTANCE_SIMULATOR..."
    sed -i '' "s/platform=iOS Simulator,name=.*/platform=iOS Simulator,id=$ACCEPTANCE_SIMULATOR/" ./muter.conf.yml
    xcrun simctl bootstatus "$ACCEPTANCE_SIMULATOR" -b > /dev/null
else
    echo " > Muter Acceptance could not be created; the runs use the simulator that muter init picked."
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

echo "🧟‍♂️ Running Muter on a project whose test command has -only-testing..."
cd ./Repositories/ProjectWithOnlyTesting

rm -rf ../ProjectWithOnlyTesting_muter_logs 2>/dev/null
"$muterdir"/muter --skip-coverage --skip-update-check > "$samplesdir"/muters_only_testing_output.txt 2>"$samplesdir"/muters_only_testing_output.stderr.log
# Leaves out the baseline run's log: its build output names every test file, including the skipped ones.
find ../ProjectWithOnlyTesting_muter_logs -name '*.log' ! -name 'baseline run.log' -exec cat {} + > "$samplesdir"/muters_only_testing_mutant_logs.txt
rm -rf ../ProjectWithOnlyTesting_muter_logs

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

# Shuts down the simulator only if this script booted it.
if [ -n "$shutdownSimulator" ]; then
    xcrun simctl shutdown "$shutdownSimulator" 2>/dev/null
fi

echo "Running tests..."

swift test --filter 'AcceptanceTests'

exitCode=$?

exit $exitCode

echo "📳📳📳📳📳📳📳 Acceptance Testing has finished 📳📳📳📳📳📳📳"
