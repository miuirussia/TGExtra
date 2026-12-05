#pragma once
#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN
// Resolves only a container granted by the running app's signing entitlements.
NSURL * _Nullable TGExtraSharedContainerURL(void);
// Publish a complete snapshot after restore/import/save, including false values.
BOOL TGExtraPublishExtensionSettings(NSDictionary<NSString *, id> *settings, NSError **error);
NSDictionary * _Nullable TGExtraExtensionSnapshot(void);
// Clear alongside the main history store. Rotates an epoch to reject in-flight writes.
BOOL TGExtraClearExtensionHistory(NSError **error);
// Called by the extension BEFORE returning a modified response to the host.
BOOL TGExtraEnqueueExtensionPacket(NSData *packet, NSString *account, int32_t function,
    NSData * _Nullable request, NSDictionary *snapshot);
// Rewritten packets have their own reservation; ordinary history cannot evict them.
BOOL TGExtraEnqueueProtectedExtensionPacket(NSData *packet, NSString *account, int32_t function,
    NSData * _Nullable request, NSDictionary *snapshot, NSArray<NSDictionary *> *timers);
// Exact Postbox identities captured BEFORE the host deletes anything.
BOOL TGExtraEnqueueExtensionDeletions(NSArray<NSDictionary *> *events, NSDictionary *snapshot);
// Best-effort notices have no retention effect and never use protected reservations.
BOOL TGExtraEnqueueExtensionNotices(NSArray<NSDictionary *> *events, NSDictionary *snapshot);
BOOL TGExtraRememberExtensionTimers(NSArray<NSDictionary *> *facts, NSString *account, NSDictionary *snapshot);
NSDictionary * _Nullable TGExtraExtensionTimers(void);
// Consumer runs under the cross-process lock; must not call another API in this header.
// Returning NO retains the entry for retry. Records are ordered and account-scoped.
BOOL TGExtraDrainExtensionPackets(BOOL (^consumer)(NSDictionary *entry));
#ifdef TGEXTRA_EXTENSION_TESTING
void TGExtraSetSharedContainerForTesting(NSURL * _Nullable root);
void TGExtraFailDeletionWriteForTesting(NSInteger index);
#endif
NS_ASSUME_NONNULL_END
