/* =========================================================================
    CMock - Automatic Mock Generation for C
    ThrowTheSwitch.org
    Copyright (c) 2007-26 Mike Karlesky, Mark VanderVoord, & Greg Williams
    SPDX-License-Identifier: MIT
========================================================================= */

#include "Types.h"
#include "UsartTransmitBufferStatus.h"

BOOL Usart_ReadyToTransmit(void)
{
  return (AT91C_BASE_US0->US_CSR & AT91C_US_TXRDY) > 0;
}
