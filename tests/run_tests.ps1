$ErrorActionPreference = 'Stop'
$projectRoot = Split-Path $PSScriptRoot -Parent
Push-Location $projectRoot
try {
    $referenceObject = Join-Path $PSScriptRoot 'forward_reference.o'
    $renameFlags = @('configure','initialize','step','terminate','U','Y','B','X','errorStatus','sampleTime','checksum') | ForEach-Object { '-Dforward_' + $_ + '=reference_forward_' + $_ }
    & gcc -std=c11 -O2 -Wall -Wextra -Werror -ICore/Inc @renameFlags -c Core/Src/forward.c -o $referenceObject
    if ($LASTEXITCODE -ne 0) { throw 'Reference controller compile failed' }
    $fastCoreFlags = @('-DPOWER_BENCH_12V_BUCK_TEST=1','-DPOWER_TEST_SKIP_OLED_ACTIVE=1','-DPOWER_CCM_CONTROL=1','-DPOWER_BENCH_FAST_BUCK=1')
    $fastFlags = $fastCoreFlags + @('-DPOWER_BENCH_24V_BUCK_TEST=0')
    $bench24Flags = $fastCoreFlags + @('-DPOWER_BENCH_24V_BUCK_TEST=1')
    # Historical reference tests keep the original150kHz execution contract.
    # Actual MAIN multirate is exercised separately below with real controllers/backend.
    $productionMainFlags = @('-DPOWER_MAIN_APPLICATION=1','-DPOWER_MAIN_ADC_SOFTWARE_ONLY=1')
    # Historical fault fixtures keep checking the rollback policy.
    $mainFlags = $productionMainFlags + @('-DPOWER_MULTIRATE_CONTROL=0','-DPOWER_MAIN_LEGACY_FAULTS=1')
    $multirateFlags = $productionMainFlags + @('-DPOWER_MULTIRATE_CONTROL=1','-DPOWER_MAIN_LEGACY_FAULTS=1')
    $mainDiagFlags = $mainFlags + @('-DPOWER_UNIFIED_DIAGNOSTICS=1')
    # Independent pre-optimization source is pinned by the published backup tag.
    $boostBaseline = 'pre-boost-t7-opt-20261107'
    $baselineCommit = (& git rev-parse ($boostBaseline + '^{}')).Trim()
    if ($LASTEXITCODE -ne 0 -or $baselineCommit -ne '307bcdd2b06b0e086968c88d3aa5e129c00e24e2') {
        throw 'Fetch the published pre-boost-t7-opt-20261107 tag before running independent Boost equivalence tests'
    }
    $boostReferenceDir = Join-Path $projectRoot '.superpowers/boost-t7-opt/reference'
    New-Item -ItemType Directory -Force -Path $boostReferenceDir | Out-Null
    foreach ($source in @('forward.c','forward_step_impl.inc')) {
        $baselineSource = @(& git show ($boostBaseline + ':Core/Src/' + $source))
        if ($LASTEXITCODE -ne 0) { throw "Cannot read baseline source: $source" }
        [IO.File]::WriteAllLines((Join-Path $boostReferenceDir $source), [string[]]$baselineSource, [Text.UTF8Encoding]::new($false))
    }
    $boostRenameFlags = @('configure','initialize','step','terminate','U','Y','B','X','errorStatus','sampleTime','checksum','voltage_updates','main_buck_step','main_full_step') | ForEach-Object { '-Dforward_' + $_ + '=boost_reference_forward_' + $_ }
    $boostSingleReferenceObject = Join-Path $PSScriptRoot 'boost_single_reference.o'
    $boostMultiReferenceObject = Join-Path $PSScriptRoot 'boost_multi_reference.o'
    # Resample the independent original algorithm at the new profile, rather
    # than falsely compare25kHz and50kHz trajectories as the same behavior.
    $boostMultiReferenceDir = Join-Path $boostReferenceDir '25k'
    New-Item -ItemType Directory -Force -Path $boostMultiReferenceDir | Out-Null
    Copy-Item -LiteralPath (Join-Path $boostReferenceDir 'forward.c'),(Join-Path $boostReferenceDir 'forward_step_impl.inc') -Destination $boostMultiReferenceDir -Force
    $rateHeader = @('#include "boost_control_rates.h"')
    foreach($rate in @('CURRENT_DT','VOLTAGE_DT','FILTER_B','FILTER_STATE','FILTER_A','PRECHARGE_B','PRECHARGE_STATE','PRECHARGE_A','DELAY_STEPS')) {
        $rateHeader += '#undef CONTROL_' + $rate
        $rateHeader += '#define CONTROL_' + $rate + ' BOOST_CONTROL_' + $rate
    }
    [IO.File]::WriteAllLines((Join-Path $boostMultiReferenceDir 'control_rates.h'), [string[]]$rateHeader, [Text.UTF8Encoding]::new($false))
    foreach ($referenceCase in @(@{Object=$boostSingleReferenceObject; Flags=$mainFlags; Dir=$boostReferenceDir}, @{Object=$boostMultiReferenceObject; Flags=$multirateFlags; Dir=$boostMultiReferenceDir})) {
        & gcc -std=c11 -O2 -Wall -Wextra -Werror -ICore/Inc @boostRenameFlags @($referenceCase.Flags) -c (Join-Path $referenceCase.Dir 'forward.c') -o $referenceCase.Object
        if ($LASTEXITCODE -ne 0) { throw 'Independent Boost reference compile failed' }
    }
    # Independent original FORWARD source, pinned before reverse replacement.
    $mirrorTag = 'pre-reverse-forward-control-20261110'
    $mirrorCommit = (& git rev-parse ($mirrorTag + '^{}')).Trim()
    if ($LASTEXITCODE -ne 0 -or $mirrorCommit -ne 'd000bfb0218a561984a27f3e56d5e5f3fb1ae33e') { throw 'Fetch the published reverse-forward baseline tag' }
    $mirrorDir = Join-Path $projectRoot '.superpowers/reverse-forward-control/reference'
    New-Item -ItemType Directory -Force -Path $mirrorDir | Out-Null
    foreach($file in @('forward.c','forward_step_impl.inc','forward.h')) {
        $sourcePrefix = if($file -eq 'forward.h'){'Core/Inc/'}else{'Core/Src/'}
        $lines = @(& git show ($mirrorTag + ':' + $sourcePrefix + $file))
        if($LASTEXITCODE -ne 0){throw "Missing independent source: $file"}
        [IO.File]::WriteAllLines((Join-Path $mirrorDir $file),[string[]]$lines,[Text.UTF8Encoding]::new($false))
    }
    $mirrorRename = @('configure','initialize','step','terminate','U','Y','B','X','errorStatus','sampleTime','checksum','voltage_updates','main_buck_step','main_boost_step','main_full_step') | ForEach-Object {'-Dforward_'+$_+'=mirror_reference_forward_'+$_}
    $mirrorSingle = Join-Path $mirrorDir 'single.o'
    $mirrorMulti = Join-Path $mirrorDir 'multi.o'
    foreach($referenceCase in @(@{Object=$mirrorSingle; Flags=$mainFlags},@{Object=$mirrorMulti; Flags=$multirateFlags})) {
        & gcc -std=c11 -O2 -Wall -Wextra -Werror -ICore/Inc @mirrorRename @($referenceCase.Flags) -c (Join-Path $mirrorDir 'forward.c') -o $referenceCase.Object
        if($LASTEXITCODE -ne 0){throw 'Independent mirrored forward reference compile failed'}
    }
    $cases = @(
        @{Name='main_adc_direction_policy_raw_test'; Sources=@('tests/main_adc_direction_policy_test.c','Core/Src/power_control.c','Core/Src/forward.c','Core/Src/reverse.c','Core/Src/pwm_plan.c','Core/Src/adc_measure.c'); Flags=($productionMainFlags + @('-Itests/power_hal','-Wno-unused-function'))}
        @{Name='main_adc_direction_policy_float_test'; Sources=@('tests/main_adc_direction_policy_test.c','Core/Src/power_control.c','Core/Src/forward.c','Core/Src/reverse.c','Core/Src/pwm_plan.c','Core/Src/adc_measure.c'); Flags=($productionMainFlags + @('-DPOWER_MULTIRATE_CONTROL=0','-Itests/power_hal','-Wno-unused-function'))}
        @{Name='scope_fixed_test'; Sources=@('tests/scope_fixed_test.c'); Flags=@('-Itests/power_hal')}
        @{Name='reverse_forward_contract_test'; Sources=@('tests/reverse_forward_contract_test.c','Core/Src/reverse.c','Core/Src/forward.c','Core/Src/pwm_plan.c'); Flags=$multirateFlags}
        @{Name='reverse_forward_equivalence_multi_test'; Sources=@('tests/reverse_forward_equivalence_test.c','Core/Src/reverse.c','Core/Src/forward.c',$mirrorMulti); Flags=$multirateFlags}
        @{Name='reverse_forward_equivalence_single_test'; Sources=@('tests/reverse_forward_equivalence_test.c','Core/Src/reverse.c','Core/Src/forward.c',$mirrorSingle); Flags=$mainFlags}
        @{Name='reverse_forward_backend_raw_test'; Sources=@('tests/reverse_forward_backend_test.c','Core/Src/power_control.c','Core/Src/forward.c','Core/Src/reverse.c','Core/Src/pwm_plan.c','Core/Src/adc_measure.c'); Flags=($multirateFlags + @('-Itests/power_hal','-Wno-unused-function'))}
        @{Name='reverse_forward_backend_float_test'; Sources=@('tests/reverse_forward_backend_test.c','Core/Src/power_control.c','Core/Src/forward.c','Core/Src/reverse.c','Core/Src/pwm_plan.c','Core/Src/adc_measure.c'); Flags=($mainFlags + @('-Itests/power_hal','-Wno-unused-function'))}
        @{Name='reverse_forward_backend_float_multi_test'; Sources=@('tests/reverse_forward_backend_test.c','Core/Src/power_control.c','Core/Src/forward.c','Core/Src/reverse.c','Core/Src/pwm_plan.c','Core/Src/adc_measure.c'); Flags=($multirateFlags + @('-DPOWER_RAW_FAST_IRQ=0','-Itests/power_hal','-Wno-unused-function'))}
        @{Name='reverse_boost_limits_raw_test'; Sources=@('tests/reverse_boost_limits_test.c','Core/Src/power_control.c','Core/Src/forward.c','Core/Src/reverse.c','Core/Src/pwm_plan.c','Core/Src/adc_measure.c'); Flags=($multirateFlags + @('-Itests/power_hal','-Wno-unused-function'))}
        @{Name='reverse_boost_limits_float_test'; Sources=@('tests/reverse_boost_limits_test.c','Core/Src/power_control.c','Core/Src/forward.c','Core/Src/reverse.c','Core/Src/pwm_plan.c','Core/Src/adc_measure.c'); Flags=($mainFlags + @('-Itests/power_hal','-Wno-unused-function'))}
        @{Name='reverse_boost_limits_float_multirate_test'; Sources=@('tests/reverse_boost_limits_test.c','Core/Src/power_control.c','Core/Src/forward.c','Core/Src/reverse.c','Core/Src/pwm_plan.c','Core/Src/adc_measure.c'); Flags=($multirateFlags + @('-DPOWER_RAW_FAST_IRQ=0','-Itests/power_hal','-Wno-unused-function'))}
        @{Name='forward_input_phase_raw_test'; Sources=@('tests/forward_input_phase_test.c','Core/Src/power_control.c','Core/Src/forward.c','Core/Src/reverse.c','Core/Src/pwm_plan.c','Core/Src/adc_measure.c'); Flags=($multirateFlags + @('-Itests/power_hal','-Wno-unused-function'))}
        @{Name='forward_input_phase_float_test'; Sources=@('tests/forward_input_phase_test.c','Core/Src/power_control.c','Core/Src/forward.c','Core/Src/reverse.c','Core/Src/pwm_plan.c','Core/Src/adc_measure.c'); Flags=($mainFlags + @('-Itests/power_hal','-Wno-unused-function'))}
        @{Name='forward_input_phase_float_multirate_test'; Sources=@('tests/forward_input_phase_test.c','Core/Src/power_control.c','Core/Src/forward.c','Core/Src/reverse.c','Core/Src/pwm_plan.c','Core/Src/adc_measure.c'); Flags=($multirateFlags + @('-DPOWER_RAW_FAST_IRQ=0','-Itests/power_hal','-Wno-unused-function'))}
        @{Name='forward_boost_rates_test'; Sources=@('tests/forward_boost_rates_test.c','Core/Src/power_control.c','Core/Src/forward.c','Core/Src/reverse.c','Core/Src/pwm_plan.c','Core/Src/adc_measure.c'); Flags=($multirateFlags + @('-Itests/power_hal','-Wno-unused-function'))}
        @{Name='forward_boost_equivalence_multirate_test'; Sources=@('tests/forward_boost_equivalence_test.c','Core/Src/forward.c',$boostMultiReferenceObject); Flags=$multirateFlags}
        @{Name='forward_boost_equivalence_single_test'; Sources=@('tests/forward_boost_equivalence_test.c','Core/Src/forward.c',$boostSingleReferenceObject); Flags=$mainFlags}
        @{Name='forward_boost_limits_raw_test'; Sources=@('tests/forward_boost_limits_test.c','Core/Src/power_control.c','Core/Src/forward.c','Core/Src/reverse.c','Core/Src/pwm_plan.c','Core/Src/adc_measure.c'); Flags=($multirateFlags + @('-Itests/power_hal','-Wno-unused-function'))}
        @{Name='forward_boost_limits_float_test'; Sources=@('tests/forward_boost_limits_test.c','Core/Src/power_control.c','Core/Src/forward.c','Core/Src/reverse.c','Core/Src/pwm_plan.c','Core/Src/adc_measure.c'); Flags=($mainFlags + @('-Itests/power_hal','-Wno-unused-function'))}
        @{Name='forward_boost_start1a_raw_test'; Sources=@('tests/forward_boost_start1a_test.c','Core/Src/power_control.c','Core/Src/forward.c','Core/Src/reverse.c','Core/Src/pwm_plan.c','Core/Src/adc_measure.c'); Flags=($multirateFlags + @('-Itests/power_hal','-Wno-unused-function'))}
        @{Name='forward_boost_start1a_float_test'; Sources=@('tests/forward_boost_start1a_test.c','Core/Src/power_control.c','Core/Src/forward.c','Core/Src/reverse.c','Core/Src/pwm_plan.c','Core/Src/adc_measure.c'); Flags=($mainFlags + @('-Itests/power_hal','-Wno-unused-function'))}
        @{Name='adc_bootstrap_phase_test'; Sources=@('tests/adc_bootstrap_phase_test.c','Core/Src/power_control.c','Core/Src/forward.c','Core/Src/reverse.c','Core/Src/pwm_plan.c','Core/Src/adc_measure.c'); Flags=($multirateFlags + @('-Itests/power_hal','-Wno-unused-function','-include','tests/adc_real_isr_flags.h'))}
        @{Name='adc_fault_diag_test'; Sources=@('tests/adc_fault_diag_test.c','Core/Src/power_control.c','Core/Src/forward.c','Core/Src/reverse.c','Core/Src/pwm_plan.c','Core/Src/adc_measure.c'); Flags=($multirateFlags + @('-Itests/power_hal','-Wno-unused-function'))}
        @{Name='oled_resume_driver_test'; Sources=@('tests/oled_resume_driver_test.c','Core/Src/OLED_IIC_Config.c'); Flags=$multirateFlags}
        @{Name='oled_frame_integration_test'; Sources=@('tests/oled_frame_integration_test.c','Core/Src/power_ui.c','Core/Src/power_menu.c','Core/Src/OLED_IIC_Config.c'); Flags=$multirateFlags}
        @{Name='event_longrun_test'; Sources=@('tests/event_backend_test.c','Core/Src/power_control.c','Core/Src/forward.c','Core/Src/reverse.c','Core/Src/pwm_plan.c','Core/Src/adc_measure.c'); Flags=($multirateFlags + @('-Itests/power_hal','-Wno-unused-function','-DPOWER_TEST_EVENT_PUBLISH=1')); Args=@('4')}
        @{Name='event_backend_test'; Sources=@('tests/event_backend_test.c','Core/Src/power_control.c','Core/Src/forward.c','Core/Src/reverse.c','Core/Src/pwm_plan.c','Core/Src/adc_measure.c'); Flags=($multirateFlags + @('-Itests/power_hal','-Wno-unused-function','-DPOWER_TEST_EVENT_PUBLISH=1'))}
        @{Name='event_poststart_test'; Sources=@('tests/event_backend_test.c','Core/Src/power_control.c','Core/Src/forward.c','Core/Src/reverse.c','Core/Src/pwm_plan.c','Core/Src/adc_measure.c'); Flags=($multirateFlags + @('-Itests/power_hal','-Wno-unused-function','-DPOWER_TEST_EVENT_PUBLISH=1')); Args=@('1')}
        @{Name='event_phase_test'; Sources=@('tests/event_backend_test.c','Core/Src/power_control.c','Core/Src/forward.c','Core/Src/reverse.c','Core/Src/pwm_plan.c','Core/Src/adc_measure.c'); Flags=($multirateFlags + @('-Itests/power_hal','-Wno-unused-function','-DPOWER_TEST_EVENT_PUBLISH=1')); Args=@('2')}
        @{Name='event_page_test'; Sources=@('tests/event_backend_test.c','Core/Src/power_control.c','Core/Src/forward.c','Core/Src/reverse.c','Core/Src/pwm_plan.c','Core/Src/adc_measure.c'); Flags=($multirateFlags + @('-Itests/power_hal','-Wno-unused-function','-DPOWER_TEST_EVENT_PUBLISH=1')); Args=@('3')}
        @{Name='pwm_density_test'; Sources=@('tests/pwm_density_test.c')}
        @{Name='raw_pdm_test'; Sources=@('tests/raw_backend_test.c','Core/Src/power_control.c','Core/Src/forward.c','Core/Src/reverse.c','Core/Src/pwm_plan.c','Core/Src/adc_measure.c'); Flags=($multirateFlags + @('-Itests/power_hal','-Wno-unused-function','-DPOWER_TEST_RAW_INTERLEAVE=1')); Args=@('4')}
        @{Name='raw_diag_rejection_test'; Sources=@('tests/raw_backend_test.c','Core/Src/power_control.c','Core/Src/forward.c','Core/Src/reverse.c','Core/Src/pwm_plan.c','Core/Src/adc_measure.c'); Flags=($multirateFlags + @('-Itests/power_hal','-Wno-unused-function','-DPOWER_TEST_RAW_INTERLEAVE=1','-DPOWER_UNIFIED_DIAGNOSTICS=1')); Args=@('2')}
        @{Name='raw_policy_test'; Sources=@('tests/raw_policy_test.c'); Flags=$multirateFlags}
        @{Name='raw_backend_test'; Sources=@('tests/raw_backend_test.c','Core/Src/power_control.c','Core/Src/forward.c','Core/Src/reverse.c','Core/Src/pwm_plan.c','Core/Src/adc_measure.c'); Flags=($multirateFlags + @('-Itests/power_hal','-Wno-unused-function','-DPOWER_TEST_RAW_INTERLEAVE=1'))}
        @{Name='raw_epoch_test'; Sources=@('tests/raw_backend_test.c','Core/Src/power_control.c','Core/Src/forward.c','Core/Src/reverse.c','Core/Src/pwm_plan.c','Core/Src/adc_measure.c'); Flags=($multirateFlags + @('-Itests/power_hal','-Wno-unused-function','-DPOWER_TEST_RAW_INTERLEAVE=1')); Args=@('1')}
        @{Name='raw_rejection_test'; Sources=@('tests/raw_backend_test.c','Core/Src/power_control.c','Core/Src/forward.c','Core/Src/reverse.c','Core/Src/pwm_plan.c','Core/Src/adc_measure.c'); Flags=($multirateFlags + @('-Itests/power_hal','-Wno-unused-function','-DPOWER_TEST_RAW_INTERLEAVE=1')); Args=@('2')}
        @{Name='raw_publication_test'; Sources=@('tests/raw_backend_test.c','Core/Src/power_control.c','Core/Src/forward.c','Core/Src/reverse.c','Core/Src/pwm_plan.c','Core/Src/adc_measure.c'); Flags=($multirateFlags + @('-Itests/power_hal','-Wno-unused-function','-DPOWER_TEST_RAW_INTERLEAVE=1')); Args=@('3')}
        @{Name='multirate_controller_test'; Sources=@('tests/multirate_controller_test.c','Core/Src/forward.c','Core/Src/reverse.c'); Flags=$multirateFlags}
        @{Name='multirate_menu_test'; Sources=@('tests/main_menu_test.c','Core/Src/power_menu.c'); Flags=$multirateFlags}
        @{Name='multirate_ui_test'; Sources=@('tests/main_ui_test.c','Core/Src/power_ui.c','Core/Src/power_menu.c'); Flags=$multirateFlags}
        @{Name='multirate_backend_test'; Sources=@('tests/multirate_backend_test.c','Core/Src/power_control.c','Core/Src/forward.c','Core/Src/reverse.c','Core/Src/pwm_plan.c','Core/Src/adc_measure.c'); Flags=($multirateFlags + @('-Itests/power_hal','-Wno-unused-function'))}
        @{Name='multirate_preempt_test'; Sources=@('tests/multirate_backend_test.c','Core/Src/power_control.c','Core/Src/forward.c','Core/Src/reverse.c','Core/Src/pwm_plan.c','Core/Src/adc_measure.c'); Flags=($multirateFlags + @('-Itests/power_hal','-Wno-unused-function','-DPOWER_TEST_WORKER_PREEMPT=1'))}
        @{Name='multirate_switching_test'; Sources=@('tests/multirate_switching_test.c','Core/Src/power_control.c','Core/Src/forward.c','Core/Src/reverse.c','Core/Src/pwm_plan.c','Core/Src/adc_measure.c'); Flags=($multirateFlags + @('-Itests/power_hal','-Wno-unused-function','-DEXTENDED_PLANT=1'))}
        @{Name='main_buck_plan_test'; Sources=@('tests/pwm_buck_plan_test.c','Core/Src/pwm_plan.c'); Flags=$mainFlags}
        @{Name='main_diag_power_test'; Sources=@('tests/power_control_test.c','Core/Src/power_control.c','Core/Src/forward.c','Core/Src/reverse.c','Core/Src/pwm_plan.c','Core/Src/adc_measure.c'); Flags=($mainDiagFlags + @('-Itests/power_hal','-Wno-unused-function'))}
        @{Name='main_diag_menu_test'; Sources=@('tests/main_menu_test.c','Core/Src/power_menu.c'); Flags=$mainDiagFlags}
        @{Name='main_forward_test'; Sources=@('tests/main_forward_test.c','Core/Src/forward.c',$referenceObject); Flags=$mainFlags}
        @{Name='main_power_control_test'; Sources=@('tests/power_control_test.c','Core/Src/power_control.c','Core/Src/forward.c','Core/Src/reverse.c','Core/Src/pwm_plan.c','Core/Src/adc_measure.c'); Flags=($mainFlags + @('-Itests/power_hal','-Wno-unused-function'))}
        @{Name='main_phase_budget_test'; Sources=@('tests/power_control_test.c','Core/Src/power_control.c','Core/Src/forward.c','Core/Src/reverse.c','Core/Src/pwm_plan.c','Core/Src/adc_measure.c'); Flags=($mainFlags + @('-Itests/power_hal','-Wno-unused-function','-DPOWER_TEST_TIMING=1'))}
        @{Name='main_power_guard_test'; Sources=@('tests/power_control_test.c','Core/Src/power_control.c','Core/Src/forward.c','Core/Src/reverse.c','Core/Src/pwm_plan.c','Core/Src/adc_measure.c'); Flags=@('-DPOWER_MAIN_APPLICATION=1','-DPOWER_MAIN_ADC_SOFTWARE_ONLY=0','-DPOWER_MULTIRATE_CONTROL=0','-DPOWER_MAIN_LEGACY_FAULTS=1','-Itests/power_hal','-Wno-unused-function')}
        @{Name='main_menu_test'; Sources=@('tests/main_menu_test.c','Core/Src/power_menu.c'); Flags=$mainFlags}
        @{Name='main_ui_test'; Sources=@('tests/main_ui_test.c','Core/Src/power_ui.c','Core/Src/power_menu.c'); Flags=$mainFlags}
        @{Name='main_menu_guard_test'; Sources=@('tests/main_menu_test.c','Core/Src/power_menu.c'); Flags=@('-DPOWER_MAIN_APPLICATION=1','-DPOWER_MAIN_ADC_SOFTWARE_ONLY=0')}
        @{Name='main_ui_guard_test'; Sources=@('tests/main_ui_test.c','Core/Src/power_ui.c','Core/Src/power_menu.c'); Flags=@('-DPOWER_MAIN_APPLICATION=1','-DPOWER_MAIN_ADC_SOFTWARE_ONLY=0')}
        @{Name='main_oled_dma_test'; Sources=@('tests/oled_dma_test.c','Core/Src/OLED_IIC_Config.c'); Flags=$mainFlags}
        @{Name='main_buck_switching_test'; Sources=@('tests/bench12_switching_test.c','Core/Src/forward.c','Core/Src/pwm_plan.c'); Flags=$mainFlags}
        @{Name='main_boost_switching_test'; Sources=@('tests/pwm_switching_test.c','Core/Src/forward.c','Core/Src/pwm_plan.c'); Flags=$mainFlags}
        @{Name='reverse_forward_safety_plant_test'; Sources=@('tests/multirate_switching_test.c','Core/Src/power_control.c','Core/Src/forward.c','Core/Src/reverse.c','Core/Src/pwm_plan.c','Core/Src/adc_measure.c'); Flags=($multirateFlags + @('-Itests/power_hal','-Wno-unused-function','-DREVERSE_FORWARD_SAFETY_RANGE=1'))}
        @{Name='power_bench24_test'; Sources=@('tests/power_control_test.c','Core/Src/power_control.c','Core/Src/forward.c','Core/Src/reverse.c','Core/Src/pwm_plan.c','Core/Src/adc_measure.c'); Flags=($bench24Flags + @('-Itests/power_hal','-Wno-unused-function'))}
        @{Name='bench24_switching_test'; Sources=@('tests/bench12_switching_test.c','Core/Src/forward.c','Core/Src/pwm_plan.c'); Flags=$bench24Flags}
        @{Name='bench24_menu_test'; Sources=@('tests/bench12_menu_test.c','Core/Src/power_menu.c'); Flags=$bench24Flags}
        @{Name='bench24_ui_test'; Sources=@('tests/power_ui_test.c','Core/Src/power_ui.c','Core/Src/power_menu.c'); Flags=($bench24Flags + @('-Wno-unused-function'))}
        @{Name='forward_buck_equivalence_test'; Sources=@('tests/forward_buck_equivalence_test.c','Core/Src/forward.c',$referenceObject); Flags=$fastFlags}
        @{Name='power_buck_fast_test'; Sources=@('tests/power_control_test.c','Core/Src/power_control.c','Core/Src/forward.c','Core/Src/reverse.c','Core/Src/pwm_plan.c','Core/Src/adc_measure.c'); Flags=($fastFlags + @('-Itests/power_hal','-Wno-unused-function'))}
        @{Name='buck_fast_switching_test'; Sources=@('tests/bench12_switching_test.c','Core/Src/forward.c','Core/Src/pwm_plan.c'); Flags=$fastFlags}
        @{Name='buck_fast_menu_test'; Sources=@('tests/bench12_menu_test.c','Core/Src/power_menu.c'); Flags=$fastFlags}
        @{Name='adc_measure_test'; Sources=@('tests/adc_measure_test.c','Core/Src/adc_measure.c')},
        @{Name='adc_acquire_test'; Sources=@('tests/adc_acquire_test.c','Core/Src/adc_acquire.c','Core/Src/adc_measure.c')},
        @{Name='pwm_control_test'; Sources=@('tests/pwm_control_test.c','Core/Src/forward.c','Core/Src/pwm_plan.c')}
        @{Name='pwm_switching_test'; Sources=@('tests/pwm_switching_test.c','Core/Src/forward.c','Core/Src/pwm_plan.c')}
        @{Name='reverse_control_test'; Sources=@('tests/reverse_control_test.c','Core/Src/reverse.c','Core/Src/pwm_plan.c')}
        @{Name='reverse_switching_test'; Sources=@('tests/reverse_switching_test.c','Core/Src/reverse.c','Core/Src/pwm_plan.c')}
        @{Name='power_control_test'; Sources=@('tests/power_control_test.c','Core/Src/power_control.c','Core/Src/forward.c','Core/Src/reverse.c','Core/Src/pwm_plan.c','Core/Src/adc_measure.c'); Flags=@('-Itests/power_hal')}
        @{Name='power_bench12_test'; Sources=@('tests/power_control_test.c','Core/Src/power_control.c','Core/Src/forward.c','Core/Src/reverse.c','Core/Src/pwm_plan.c','Core/Src/adc_measure.c'); Flags=@('-Itests/power_hal','-DPOWER_BENCH_12V_BUCK_TEST=1','-Wno-unused-function')}
        @{Name='power_unified_diag_test'; Sources=@('tests/power_control_test.c','Core/Src/power_control.c','Core/Src/forward.c','Core/Src/reverse.c','Core/Src/pwm_plan.c','Core/Src/adc_measure.c'); Flags=@('-Itests/power_hal','-DPOWER_BENCH_12V_BUCK_TEST=1','-DPOWER_TEST_SKIP_OLED_ACTIVE=1','-DPOWER_UNIFIED_DIAGNOSTICS=1','-Wno-unused-function')}
        @{Name='power_ccm_base_test'; Sources=@('tests/power_control_test.c','Core/Src/power_control.c','Core/Src/forward.c','Core/Src/reverse.c','Core/Src/pwm_plan.c','Core/Src/adc_measure.c'); Flags=@('-Itests/power_hal','-DPOWER_BENCH_12V_BUCK_TEST=1','-DPOWER_TEST_SKIP_OLED_ACTIVE=1','-DPOWER_UNIFIED_DIAGNOSTICS=0','-DPOWER_CCM_CONTROL=1','-Wno-unused-function')}
        @{Name='bench12_menu_test'; Sources=@('tests/bench12_menu_test.c','Core/Src/power_menu.c'); Flags=@('-DPOWER_BENCH_12V_BUCK_TEST=1')}
        @{Name='unified_diag_menu_test'; Sources=@('tests/bench12_menu_test.c','Core/Src/power_menu.c'); Flags=@('-DPOWER_BENCH_12V_BUCK_TEST=1','-DPOWER_TEST_SKIP_OLED_ACTIVE=1','-DPOWER_UNIFIED_DIAGNOSTICS=1')}
        @{Name='ccm_diag_menu_test'; Sources=@('tests/bench12_menu_test.c','Core/Src/power_menu.c'); Flags=@('-DPOWER_BENCH_12V_BUCK_TEST=1','-DPOWER_TEST_SKIP_OLED_ACTIVE=1','-DPOWER_UNIFIED_DIAGNOSTICS=1','-DPOWER_CCM_CONTROL=1')}
        @{Name='ccm_base_menu_test'; Sources=@('tests/bench12_menu_test.c','Core/Src/power_menu.c'); Flags=@('-DPOWER_BENCH_12V_BUCK_TEST=1','-DPOWER_TEST_SKIP_OLED_ACTIVE=1','-DPOWER_UNIFIED_DIAGNOSTICS=0','-DPOWER_CCM_CONTROL=1')}
        @{Name='bench12_switching_test'; Sources=@('tests/bench12_switching_test.c','Core/Src/forward.c','Core/Src/pwm_plan.c'); Flags=@('-DPOWER_BENCH_12V_BUCK_TEST=1')}
        @{Name='power_protection_test'; Sources=@('tests/power_protection_test.c','Core/Src/power_protection.c'); Flags=@('-Itests/power_hal','-DPOWER_OCP_WIRING_CONFIRMED=1')}
        @{Name='power_protection_unconfirmed_test'; Sources=@('tests/power_protection_test.c','Core/Src/power_protection.c'); Flags=@('-Itests/power_hal','-DPOWER_OCP_WIRING_CONFIRMED=0')}
        @{Name='power_menu_test'; Sources=@('tests/power_menu_test.c','Core/Src/power_menu.c')}
        @{Name='power_ui_test'; Sources=@('tests/power_ui_test.c','Core/Src/power_ui.c','Core/Src/power_menu.c')}
        @{Name='power_ui_oled_mute_test'; Sources=@('tests/power_ui_test.c','Core/Src/power_ui.c','Core/Src/power_menu.c'); Flags=@('-DPOWER_BENCH_12V_BUCK_TEST=1','-DPOWER_TEST_SKIP_OLED_ACTIVE=1','-Wno-unused-function')}
        @{Name='power_ui_live_test'; Sources=@('tests/power_ui_test.c','Core/Src/power_ui.c','Core/Src/power_menu.c'); Flags=($fastFlags + @('-Wno-unused-function'))}
        @{Name='power_ui_fast_mute_test'; Sources=@('tests/power_ui_test.c','Core/Src/power_ui.c','Core/Src/power_menu.c'); Flags=($fastFlags + @('-DPOWER_BENCH_LIVE_OLED=0','-Wno-unused-function'))}
        @{Name='oled_dma_test'; Sources=@('tests/oled_dma_test.c','Core/Src/OLED_IIC_Config.c'); Flags=$fastFlags}
        # The existing vendor font header uses flattened arrays and unused bitmaps.
        @{Name='oled_render_test'; Sources=@('tests/oled_render_test.c','Core/Src/OLED_Function.c','Core/Src/OLED_IIC_Config.c','Core/Src/power_menu.c'); Flags=@('-Wno-missing-braces','-Wno-unused-variable')}
    )
    foreach ($case in $cases) {
        $executable = Join-Path $PSScriptRoot ($case.Name + '.exe')
        $extraFlags = @()
        if ($case.ContainsKey('Flags')) { $extraFlags = @($case.Flags) }
        & gcc -std=c11 -O2 -Wall -Wextra -Werror @extraFlags -ICore/Inc -Itests @($case.Sources) -lm -o $executable
        if ($LASTEXITCODE -ne 0) { throw "$($case.Name) compile failed" }
        $caseArgs=@()
        if($case.ContainsKey('Args')){$caseArgs=@($case.Args)}
        & $executable @caseArgs
        if ($LASTEXITCODE -ne 0) { throw "$($case.Name) failed" }
        Write-Output "$($case.Name): PASS"
    }
} finally {
    Pop-Location
}
