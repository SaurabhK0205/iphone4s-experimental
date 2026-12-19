#import <Foundation/Foundation.h>

NSString *PAValidateCommandPayload(NSDictionary *cmdDict, NSString **outErrorCode, NSString **outErrorDetails);
BOOL PAIsValidSoundName(NSString *name);
BOOL PAIsValidExpressionName(NSString *name);
BOOL PAIsValidOrientationName(NSString *name);
BOOL PAIsValidCameraName(NSString *name, BOOL allowBoth);
BOOL PAIsValidVoiceSpeaker(NSString *speaker);
BOOL PAIsValidSleepMode(NSString *mode);
BOOL PAIsValidAudioFilePath(NSString *path);
BOOL PAIsValidEdgeWebSocketURL(NSString *urlString);
BOOL PAIsStrictJSONBoolean(id obj);
BOOL PAIsStrictJSONNumber(id obj);
