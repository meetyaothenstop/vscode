#include <assert.h>
#include <setjmp.h>
#include <stdio.h>
#include "key.h"

void HAL_Delay(uint32_t ms);
#include "../Core/Src/scope_fixed.c"

HRTIM_TypeDef test_hrtim1;
static jmp_buf finished;
static unsigned tick;
/* Hold START across reset, release, start, hold both, release STOP first,
 * then release START and make a fresh start. */
static const unsigned start_down[]  = {1,1,0,1,1,1,1,0,1};
static const unsigned start_event[] = {0,1,0,1,0,1,1,0,1};
static const unsigned stop_down[]   = {0,0,0,0,0,1,0,0,0};
static const unsigned expected[]    = {0,0,0,1,1,0,0,0,1};
static unsigned enabled;

void Key_Init(void) {}
void Key_Scan(void) {}
uint8_t Key_IsDown(uint8_t key) {
    assert(key == KEY_ID_3 || key == KEY_ID_4);
    return key == KEY_ID_4 ? stop_down[tick] : start_down[tick];
}
uint8_t Key_IsPressed(uint8_t key) {
    assert(key == KEY_ID_3);
    return start_event[tick];
}
void Error_Handler(void) { assert(0); }
HAL_StatusTypeDef HAL_HRTIM_WaveformCounterStart(HRTIM_HandleTypeDef *h, uint32_t timers) {
    assert(timers == (HRTIM_TIMERID_TIMER_A | HRTIM_TIMERID_TIMER_B));
    assert(h->Instance->sCommonRegs.ODISR == 15);
    assert(h->Instance->sTimerxRegs[HRTIM_TIMERINDEX_TIMER_A].CMP1xR == 16960);
    assert(h->Instance->sTimerxRegs[HRTIM_TIMERINDEX_TIMER_B].CMP1xR == 8960);
    assert(h->Instance->sCommonRegs.CR2 == (HRTIM_CR2_TASWU | HRTIM_CR2_TBSWU |
                                           HRTIM_CR2_TARST | HRTIM_CR2_TBRST));
    return HAL_OK;
}
void HAL_Delay(uint32_t ms) {
    assert(ms == 1);
    if (test_hrtim1.sCommonRegs.ODISR) enabled = 0;
    if (test_hrtim1.sCommonRegs.OENR) {
        assert(test_hrtim1.sCommonRegs.OENR == 15);
        enabled = 1;
    }
    assert(enabled == expected[tick]);
    test_hrtim1.sCommonRegs.OENR = test_hrtim1.sCommonRegs.ODISR = 0;
    if (++tick == sizeof(expected)/sizeof(expected[0])) longjmp(finished, 1);
}
int main(void) {
    HRTIM_HandleTypeDef h = { HRTIM1 };
    if (setjmp(finished) == 0) ScopeFixed_Run(&h);
    puts("PASS: fixed compares, preload, boot inhibit, start, STOP priority, restart");
    return 0;
}
