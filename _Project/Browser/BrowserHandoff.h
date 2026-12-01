#import <Foundation/Foundation.h>

// Names of the hand-offs that arrive from outside the view controller (Siri intent, Top Shelf link): each
// stores its payload in UserDefaults under a key, so that it survives a cold start, and posts a notification.
// BrowserSearchIntent.swift writes the same voice search key and notification name as plain strings.

/// Keyword spoken to Siri, waiting to be searched.
static NSString * const kBrowserPendingVoiceSearchKey = @"PendingVoiceSearch";
static NSString * const kBrowserPendingVoiceSearchNotification = @"BrowserPendingVoiceSearch";

/// tvbrowser://continue?url=...&position=... opened from the Top Shelf, waiting to be played.
static NSString * const kBrowserPendingContinueKey = @"PendingContinueURL";
static NSString * const kBrowserPendingContinueNotification = @"BrowserPendingContinue";
