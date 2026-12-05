#pragma once
#import <Foundation/Foundation.h>
// Returns original bytes when account, schema, budget or durable handoff is unavailable.
NSData *TGExtraProcessNotificationPacket(NSData *data, NSString *account, int32_t function, NSData *request);
#ifdef TGEXTRA_EXTENSION_TESTING
void TGExtraSetNotificationSchemaForTesting(NSData *schema);
#endif
