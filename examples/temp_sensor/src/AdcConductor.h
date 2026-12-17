/* =========================================================================
    CMock - Automatic Mock Generation for C
    ThrowTheSwitch.org
    Copyright (c) 2007-26 Mike Karlesky, Mark VanderVoord, & Greg Williams
    SPDX-License-Identifier: MIT
========================================================================= */

#ifndef _ADCCONDUCTOR_H
#define _ADCCONDUCTOR_H

void AdcConductor_Init(void);
void AdcConductor_Run(void);

BOOL AdcConductor_JustHereToTest(void);
BOOL AdcConductor_AlsoHereToTest(void);
BOOL AdcConductor_YetAnotherTest(void);

#endif // _ADCCONDUCTOR_H
