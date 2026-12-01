#define main legacy_test_main
#include "power_control_test.c"
#undef main

static void check_adc_stop(void)
{
    CHECK(power_status.fault == 0U && power_status.state == POWER_STOPPED);
    CHECK(!Power_IsStartPending() && !Power_SamplesAreValid() && !enabled_outputs);
}

static void check_mode(unsigned mode)
{
    const float left = mode < 3U ? 12.0f : 0.0f;
    const float right = mode < 3U ? 0.0f : 12.0f;
    const float target = mode % 2U ? 6.0f : 18.0f;
    const float opposing_current = mode < 3U ? -1.2f : 1.2f;
    const unsigned phases[] = {0U, 1U, 30U, 31U, 33U};

    for (unsigned phase = 0; phase < sizeof(phases) / sizeof(phases[0]); ++phase) {
        stopped_samples(left, right, 0);
        CHECK(request(mode, target));
        for (unsigned n = 0; n < phases[phase]; ++n) period(left, right, 0);
        irq(left, right, 0, phase % 2U ? ADC_ISR_JEOS | ADC_ISR_JQOVF : 0U, 1000U, 640U);
        check_adc_stop();
        period(left, right, 0);
        CHECK(power_status.state == POWER_STOPPED && !enabled_outputs);
        CHECK(Power_SamplesAreValid() && request(mode, target));
        stop();
    }
    start_running(mode, 12, target);
    next_input_flags = 0U;
    period(left, right, 0);
    if (mode < 3U) check_adc_stop();
    else CHECK(power_status.state == POWER_RUNNING && !power_status.fault && enabled_outputs);

    start_running(mode, 12, target);
    for (unsigned n = 0; n < 17U; ++n) {
        period(left, right, opposing_current);
#if POWER_MULTIRATE_CONTROL
        before_call(); Power_ControlIRQ(); after_call();
#endif
        CHECK(power_status.state == POWER_RUNNING && !power_status.fault && enabled_outputs);
    }
    period(left, right, mode < 3U ? -7.6f : 7.6f);
    expect_fault(POWER_FAULT_CURRENT);
}

int main(void)
{
    cold_boot();
    for (unsigned mode = 1; mode <= 4; ++mode) check_mode(mode);
    puts("MAIN ADC loss stops without code 1; opposing current without code 16; absolute overcurrent still trips: PASS");
    return 0;
}
