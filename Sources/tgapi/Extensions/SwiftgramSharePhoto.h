#pragma once
#import <UIKit/UIKit.h>
// Returns an MTSignal with the official TGItemProviderSignals output dictionary.
id TGExtraSharePhotoSignal(NSItemProvider *provider, CGFloat dimension, CGFloat quality, id (^fallback)(void));
void TGExtraCancelSharePhotoOperations(void);
// Exposed for real ImageIO / Catalyst tests; the provider URL is borrowed until this returns.
NSDictionary *TGExtraDownsampleSharePhoto(NSURL *url, CGFloat dimension, CGFloat quality, BOOL (^cancelled)(void));
