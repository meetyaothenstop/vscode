#include "scope_fixed.h"
#include "key.h"
#include "pwm_plan.h"

/* MOSFETs removed. No power-stage control loop is started in this image. */
void ScopeFixed_Run(HRTIM_HandleTypeDef *timer)
{
    const uint32_t outputs = HRTIM_OUTPUT_TA1 | HRTIM_OUTPUT_TA2 |
                             HRTIM_OUTPUT_TB1 | HRTIM_OUTPUT_TB2;
    HRTIM_TypeDef *regs = timer->Instance;
    uint8_t wait_for_release = 1U;

    regs->sCommonRegs.ODISR = outputs;
    /* Offset the rising dead time to obtain 50% (right) and 25% (left)
     * high-side active time at the MCU pins. */
    regs->sTimerxRegs[HRTIM_TIMERINDEX_TIMER_A].CMP1xR =
        PWM_PERIOD_TICKS / 2U + PWM_DEADTIME_TICKS;
    regs->sTimerxRegs[HRTIM_TIMERINDEX_TIMER_B].CMP1xR =
        PWM_PERIOD_TICKS / 4U + PWM_DEADTIME_TICKS;
    regs->sCommonRegs.CR2 = HRTIM_CR2_TASWU | HRTIM_CR2_TBSWU |
                            HRTIM_CR2_TARST | HRTIM_CR2_TBRST;
    if (HAL_HRTIM_WaveformCounterStart(timer, HRTIM_TIMERID_TIMER_A |
                                              HRTIM_TIMERID_TIMER_B) != HAL_OK) {
        Error_Handler();
    }

    Key_Init();
    for (;;) {
        Key_Scan();
        uint8_t start_event = Key_IsPressed(KEY_ID_3);
        uint8_t start_down = Key_IsDown(KEY_ID_3);
        if (Key_IsDown(KEY_ID_4)) {
            regs->sCommonRegs.ODISR = outputs;
            wait_for_release = 1U;
        } else if (wait_for_release) {
            wait_for_release = start_down;
        } else if (start_event && start_down) {
            regs->sCommonRegs.OENR = outputs;
        }
        HAL_Delay(1);
    }
}
