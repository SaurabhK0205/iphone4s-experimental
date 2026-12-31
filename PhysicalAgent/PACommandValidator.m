#import "PACommandValidator.h"
#import <math.h>

BOOL PAIsStrictJSONBoolean(id obj) {
    if (!obj) return NO;
    if (obj == (id)kCFBooleanTrue || obj == (id)kCFBooleanFalse) return YES;
    return ([obj isKindOfClass:[NSNumber class]] &&
            CFGetTypeID((CFTypeRef)obj) == CFBooleanGetTypeID());
}

BOOL PAIsStrictJSONNumber(id obj) {
    if (!obj || ![obj isKindOfClass:[NSNumber class]]) return NO;
    if (obj == (id)kCFBooleanTrue || obj == (id)kCFBooleanFalse) return NO;
    if (CFGetTypeID((CFTypeRef)obj) == CFBooleanGetTypeID()) return NO;
    double v = [obj doubleValue];
    return !isnan(v) && !isinf(v);
}

BOOL PAIsValidSoundName(NSString *name) {
    if (![name isKindOfClass:[NSString class]] || [name length] == 0 || [name length] > 32) return NO;
    static NSSet *allowed = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        allowed = [[NSSet alloc] initWithObjects:
            @"tock", @"chirp", @"robot", @"confirm", @"tink",
            @"begin", @"cancel", @"shutter", @"tweet", @"mail", @"beep", @"alarm", nil];
    });
    return [allowed containsObject:name];
}

BOOL PAIsValidExpressionName(NSString *name) {
    if (![name isKindOfClass:[NSString class]] || [name length] == 0 || [name length] > 32) return NO;
    static NSSet *allowed = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        allowed = [[NSSet alloc] initWithObjects:
            @"neutral", @"happy", @"glee",
            @"blink_high", @"blink-high", @"blinkhigh",
            @"blink_low", @"blink-low", @"blinklow",
            @"sad_down", @"sad_looking_down", @"sad",
            @"sad_up", @"sad_looking_up", @"pleading",
            @"worried", @"focused", @"determined", @"focused_determined",
            @"annoyed", @"surprised", @"skeptic", @"skepticism", @"skeptical",
            @"frustrated", @"bored", @"frustrated_bored", @"unimpressed",
            @"sleepy", @"sleepy_eyes", @"sleep", @"asleep",
            @"suspicious", @"squint",
            @"angry", @"anger", @"furious", @"fury",
            @"scared", @"fear",
            @"awe", @"amazement",
            @"disgust", @"curious", @"thinking", @"alert", @"confused",
            @"listening", @"amused", @"awaiting_reply", @"error",
            @"glance_left", @"glance_right", nil];
    });
    return [allowed containsObject:[name lowercaseString]];
}

BOOL PAIsValidOrientationName(NSString *name) {
    if (![name isKindOfClass:[NSString class]]) return NO;
    static NSSet *allowed = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        allowed = [[NSSet alloc] initWithObjects:
            @"portrait", @"landscape_left", @"landscape_right", @"landscape", @"upside_down", nil];
    });
    return [allowed containsObject:name];
}

BOOL PAIsValidCameraName(NSString *name, BOOL allowBoth) {
    if (![name isKindOfClass:[NSString class]]) return NO;
    if ([name isEqualToString:@"front"] || [name isEqualToString:@"back"]) return YES;
    return allowBoth && [name isEqualToString:@"both"];
}

BOOL PAIsValidVoiceSpeaker(NSString *speaker) {
    if (![speaker isKindOfClass:[NSString class]]) return NO;
    static NSSet *allowed = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        allowed = [[NSSet alloc] initWithObjects:
            @"troy", @"daniel", @"draco", @"orion", @"angus", @"hyperion", nil];
    });
    return [allowed containsObject:[speaker lowercaseString]];
}

BOOL PAIsValidSleepMode(NSString *mode) {
    if (![mode isKindOfClass:[NSString class]]) return NO;
    return ([mode isEqualToString:@"ambient"] || [mode isEqualToString:@"standby"] || [mode isEqualToString:@"obsidian"]);
}

BOOL PAIsValidAudioFilePath(NSString *path) {
    if (![path isKindOfClass:[NSString class]] || [path length] == 0 || [path length] > 512) return NO;
    if ([path rangeOfString:@".."].location != NSNotFound) return NO;
    NSString *std = [path stringByStandardizingPath];
    return [std hasPrefix:@"/tmp/"] || [std hasPrefix:@"/private/tmp/"];
}

BOOL PAIsValidEdgeWebSocketURL(NSString *urlString) {
    if (![urlString isKindOfClass:[NSString class]] || [urlString length] == 0 || [urlString length] > 1024) return NO;
    NSURL *url = [NSURL URLWithString:urlString];
    if (!url) return NO;
    NSString *scheme = [[url scheme] lowercaseString];
    NSString *host = [[url host] lowercaseString];
    // PAEdgeWebSocketClient enforces TLS (wss://) for all connections.
    return ([scheme isEqualToString:@"wss"] && [host length] > 0);
}

static BOOL PAFail(NSString **outErr, NSString **outDetails, NSString *code, NSString *details) {
    if (outErr) *outErr = code;
    if (outDetails) *outDetails = details;
    return NO;
}

static BOOL PAValidateFloatField(NSDictionary *dict, NSString *key, double minVal, double maxVal, BOOL required, NSString **err, NSString **det) {
    id obj = [dict objectForKey:key];
    if (!obj) {
        if (required) return PAFail(err, det, @"missing_parameter", [NSString stringWithFormat:@"'%@' parameter required", key]);
        return YES;
    }
    if (!PAIsStrictJSONNumber(obj)) {
        return PAFail(err, det, @"invalid_parameter", [NSString stringWithFormat:@"'%@' must be a finite number", key]);
    }
    double v = [obj doubleValue];
    if (v < minVal || v > maxVal) {
        return PAFail(err, det, @"invalid_parameter", [NSString stringWithFormat:@"'%@' out of range [%.2f, %.2f]", key, minVal, maxVal]);
    }
    return YES;
}

NSString *PAValidateCommandPayload(NSDictionary *cmdDict, NSString **outErrorCode, NSString **outErrorDetails) {
    if (![cmdDict isKindOfClass:[NSDictionary class]]) {
        PAFail(outErrorCode, outErrorDetails, @"invalid_json", @"Payload must be a JSON object");
        return nil;
    }

    id tokenObj = [cmdDict objectForKey:@"token"];
    if (tokenObj && ![tokenObj isKindOfClass:[NSString class]]) {
        PAFail(outErrorCode, outErrorDetails, @"invalid_parameter", @"'token' must be a string");
        return nil;
    }

    id cmdObj = [cmdDict objectForKey:@"command"];
    if (![cmdObj isKindOfClass:[NSString class]] || [(NSString *)cmdObj length] == 0 || [(NSString *)cmdObj length] > 64) {
        PAFail(outErrorCode, outErrorDetails, @"invalid_command", @"'command' must be a non-empty string");
        return nil;
    }
    NSString *cmd = (NSString *)cmdObj;

    if ([cmd isEqualToString:@"ping"] || [cmd isEqualToString:@"vibrate"] ||
        [cmd isEqualToString:@"zen"] || [cmd isEqualToString:@"blink"] ||
        [cmd isEqualToString:@"screenshot"] || [cmd isEqualToString:@"edge_disconnect"] ||
        [cmd isEqualToString:@"edge_status"] || [cmd isEqualToString:@"telemetry"]) {
        return cmd;
    }

    if ([cmd isEqualToString:@"sound"]) {
        if (!PAIsValidSoundName([cmdDict objectForKey:@"name"])) {
            PAFail(outErrorCode, outErrorDetails, @"invalid_parameter", @"'name' must be a supported system sound");
            return nil;
        }
        return cmd;
    }

    if ([cmd isEqualToString:@"play_audio"]) {
        id pathObj = [cmdDict objectForKey:@"path"];
        id nameObj = [cmdDict objectForKey:@"name"];
        if (!pathObj && !nameObj) {
            PAFail(outErrorCode, outErrorDetails, @"missing_parameter", @"'path' or 'name' parameter required");
            return nil;
        }
        if (pathObj && !PAIsValidAudioFilePath(pathObj)) {
            PAFail(outErrorCode, outErrorDetails, @"invalid_parameter", @"'path' must be an audio path under /tmp/");
            return nil;
        }
        if (nameObj && !pathObj && !PAIsValidSoundName(nameObj)) {
            PAFail(outErrorCode, outErrorDetails, @"invalid_parameter", @"'name' must be a supported system sound");
            return nil;
        }
        return cmd;
    }

    if ([cmd isEqualToString:@"expression"]) {
        if (!PAIsValidExpressionName([cmdDict objectForKey:@"name"])) {
            PAFail(outErrorCode, outErrorDetails, @"invalid_parameter", @"'name' must be a supported expression");
            return nil;
        }
        if (!PAValidateFloatField(cmdDict, @"duration", 0.0, 60.0, NO, outErrorCode, outErrorDetails)) return nil;
        return cmd;
    }

    if ([cmd isEqualToString:@"look_at"]) {
        if (!PAValidateFloatField(cmdDict, @"x", -1.0, 1.0, NO, outErrorCode, outErrorDetails)) return nil;
        if (!PAValidateFloatField(cmdDict, @"y", -1.0, 1.0, NO, outErrorCode, outErrorDetails)) return nil;
        if (!PAValidateFloatField(cmdDict, @"duration", 0.0, 60.0, NO, outErrorCode, outErrorDetails)) return nil;
        return cmd;
    }

    if ([cmd isEqualToString:@"procedural_eye_params"]) {
        id leftObj = [cmdDict objectForKey:@"left"];
        id rightObj = [cmdDict objectForKey:@"right"];
        if (!leftObj && !rightObj) {
            PAFail(outErrorCode, outErrorDetails, @"invalid_parameter", @"'left' or 'right' array is required");
            return nil;
        }
        if (leftObj) {
            if (![leftObj isKindOfClass:[NSArray class]]) {
                PAFail(outErrorCode, outErrorDetails, @"invalid_parameter", @"'left' must be an array");
                return nil;
            }
            NSArray *leftArr = (NSArray *)leftObj;
            if ([leftArr count] < 25 || [leftArr count] > 32) {
                PAFail(outErrorCode, outErrorDetails, @"invalid_parameter", @"'left' array must have 25..32 elements");
                return nil;
            }
            for (id item in leftArr) {
                if (!PAIsStrictJSONNumber(item)) {
                    PAFail(outErrorCode, outErrorDetails, @"invalid_parameter", @"'left' elements must be finite numbers");
                    return nil;
                }
            }
        }
        if (rightObj) {
            if (![rightObj isKindOfClass:[NSArray class]]) {
                PAFail(outErrorCode, outErrorDetails, @"invalid_parameter", @"'right' must be an array");
                return nil;
            }
            NSArray *rightArr = (NSArray *)rightObj;
            if ([rightArr count] < 25 || [rightArr count] > 32) {
                PAFail(outErrorCode, outErrorDetails, @"invalid_parameter", @"'right' array must have 25..32 elements");
                return nil;
            }
            for (id item in rightArr) {
                if (!PAIsStrictJSONNumber(item)) {
                    PAFail(outErrorCode, outErrorDetails, @"invalid_parameter", @"'right' elements must be finite numbers");
                    return nil;
                }
            }
        }
        if (!PAValidateFloatField(cmdDict, @"duration", 0.0, 60.0, NO, outErrorCode, outErrorDetails)) return nil;
        return cmd;
    }

    if ([cmd isEqualToString:@"scanlines"]) {
        if (!PAValidateFloatField(cmdDict, @"opacity", 0.0, 0.4, NO, outErrorCode, outErrorDetails)) return nil;
        return cmd;
    }

    if ([cmd isEqualToString:@"status"]) {
        id titleObj = [cmdDict objectForKey:@"title"];
        id textObj = [cmdDict objectForKey:@"text"];
        id subObj = [cmdDict objectForKey:@"subtitle"];
        if (titleObj && (![titleObj isKindOfClass:[NSString class]] || [(NSString *)titleObj length] > 512)) {
            PAFail(outErrorCode, outErrorDetails, @"invalid_parameter", @"'title' must be a string <= 512 chars");
            return nil;
        }
        if (textObj && (![textObj isKindOfClass:[NSString class]] || [(NSString *)textObj length] > 512)) {
            PAFail(outErrorCode, outErrorDetails, @"invalid_parameter", @"'text' must be a string <= 512 chars");
            return nil;
        }
        if (subObj && (![subObj isKindOfClass:[NSString class]] || [(NSString *)subObj length] > 1024)) {
            PAFail(outErrorCode, outErrorDetails, @"invalid_parameter", @"'subtitle' must be a string <= 1024 chars");
            return nil;
        }
        return cmd;
    }

    if ([cmd isEqualToString:@"speaking"] || [cmd isEqualToString:@"reduced_motion"] || [cmd isEqualToString:@"torch"]) {
        if (!PAIsStrictJSONBoolean([cmdDict objectForKey:@"enable"])) {
            PAFail(outErrorCode, outErrorDetails, @"invalid_parameter", @"'enable' parameter must be a JSON boolean");
            return nil;
        }
        return cmd;
    }

    if ([cmd isEqualToString:@"orientation"]) {
        id orientObj = [cmdDict objectForKey:@"orientation"];
        if (orientObj && !PAIsValidOrientationName(orientObj)) {
            PAFail(outErrorCode, outErrorDetails, @"invalid_parameter", @"'orientation' must be portrait, landscape_left, landscape_right, landscape, or upside_down");
            return nil;
        }
        return cmd;
    }

    if ([cmd isEqualToString:@"brightness"]) {
        if (!PAValidateFloatField(cmdDict, @"level", 0.0, 1.0, NO, outErrorCode, outErrorDetails)) return nil;
        return cmd;
    }

    if ([cmd isEqualToString:@"wake"]) {
        id reasonObj = [cmdDict objectForKey:@"reason"];
        if (reasonObj && (![reasonObj isKindOfClass:[NSString class]] || [(NSString *)reasonObj length] > 128)) {
            PAFail(outErrorCode, outErrorDetails, @"invalid_parameter", @"'reason' must be a string <= 128 chars");
            return nil;
        }
        return cmd;
    }

    if ([cmd isEqualToString:@"sleep"]) {
        id modeObj = [cmdDict objectForKey:@"mode"];
        if (modeObj && !PAIsValidSleepMode(modeObj)) {
            PAFail(outErrorCode, outErrorDetails, @"invalid_parameter", @"'mode' must be ambient, standby, or obsidian");
            return nil;
        }
        return cmd;
    }

    if ([cmd isEqualToString:@"standby_config"]) {
        if (!PAValidateFloatField(cmdDict, @"idle_timeout", 5.0, 86400.0, NO, outErrorCode, outErrorDetails)) return nil;
        if (!PAValidateFloatField(cmdDict, @"standby_timeout", 10.0, 86400.0, NO, outErrorCode, outErrorDetails)) return nil;
        return cmd;
    }

    if ([cmd isEqualToString:@"set_proximity_mode"]) {
        id modeObj = [cmdDict objectForKey:@"mode"];
        if (modeObj) {
            if (!PAIsStrictJSONNumber(modeObj)) {
                PAFail(outErrorCode, outErrorDetails, @"invalid_parameter", @"'mode' must be a finite integer in [0, 3]");
                return nil;
            }
            double mv = [modeObj doubleValue];
            if (mv < 0.0 || mv > 3.0 || floor(mv) != mv) {
                PAFail(outErrorCode, outErrorDetails, @"invalid_parameter", @"'mode' must be an integer in [0, 3]");
                return nil;
            }
        }
        return cmd;
    }

    if ([cmd isEqualToString:@"snapshot"] || [cmd isEqualToString:@"probe_luminance"]) {
        id camObj = [cmdDict objectForKey:@"camera"];
        if (camObj && !PAIsValidCameraName(camObj, NO)) {
            PAFail(outErrorCode, outErrorDetails, @"invalid_parameter", @"'camera' must be 'front' or 'back'");
            return nil;
        }
        return cmd;
    }

    if ([cmd isEqualToString:@"record_audio"]) {
        if (!PAValidateFloatField(cmdDict, @"duration", 0.1, 30.0, NO, outErrorCode, outErrorDetails)) return nil;
        return cmd;
    }

    if ([cmd isEqualToString:@"edge_connect"]) {
        id urlObj = [cmdDict objectForKey:@"url"];
        id edgeTokObj = [cmdDict objectForKey:@"edge_token"];
        if (urlObj && !PAIsValidEdgeWebSocketURL(urlObj)) {
            PAFail(outErrorCode, outErrorDetails, @"invalid_parameter", @"'url' must be a valid wss:// URL");
            return nil;
        }
        if (edgeTokObj && (![edgeTokObj isKindOfClass:[NSString class]] || [(NSString *)edgeTokObj length] > 1024)) {
            PAFail(outErrorCode, outErrorDetails, @"invalid_parameter", @"'edge_token' must be a string <= 1024 chars");
            return nil;
        }
        return cmd;
    }

    if ([cmd isEqualToString:@"edge_set_voice"]) {
        if (!PAIsValidVoiceSpeaker([cmdDict objectForKey:@"speaker"])) {
            PAFail(outErrorCode, outErrorDetails, @"invalid_parameter", @"'speaker' must be a supported voice");
            return nil;
        }
        return cmd;
    }

    if ([cmd isEqualToString:@"edge_turn"]) {
        id textObj = [cmdDict objectForKey:@"text"];
        if (![textObj isKindOfClass:[NSString class]] || [(NSString *)textObj length] == 0 || [(NSString *)textObj length] > 2000) {
            PAFail(outErrorCode, outErrorDetails, @"invalid_parameter", @"'text' must be a non-empty string <= 2000 chars");
            return nil;
        }
        id visObj = [cmdDict objectForKey:@"with_vision"];
        if (visObj && !PAIsStrictJSONBoolean(visObj)) {
            PAFail(outErrorCode, outErrorDetails, @"invalid_parameter", @"'with_vision' must be a JSON boolean");
            return nil;
        }
        id camObj = [cmdDict objectForKey:@"camera"];
        if (camObj && !PAIsValidCameraName(camObj, YES)) {
            PAFail(outErrorCode, outErrorDetails, @"invalid_parameter", @"'camera' must be 'front', 'back', or 'both'");
            return nil;
        }
        return cmd;
    }

    if ([cmd isEqualToString:@"wake_listen"]) {
        id enObj = [cmdDict objectForKey:@"enabled"];
        if (enObj && !PAIsStrictJSONBoolean(enObj)) {
            PAFail(outErrorCode, outErrorDetails, @"invalid_parameter", @"'enabled' must be a JSON boolean");
            return nil;
        }
        return cmd;
    }

    if ([cmd isEqualToString:@"edge_voice_turn"]) {
        id durObj = [cmdDict objectForKey:@"duration"];
        if (durObj) {
            if (!PAIsStrictJSONNumber(durObj)) {
                PAFail(outErrorCode, outErrorDetails, @"invalid_parameter", @"'duration' must be a finite number");
                return nil;
            }
            double dv = [durObj doubleValue];
            if (dv != 0.0 && (dv < 0.5 || dv > 30.0)) {
                PAFail(outErrorCode, outErrorDetails, @"invalid_parameter", @"'duration' must be 0 (VAD) or in [0.5, 30.0]");
                return nil;
            }
        }
        id visObj = [cmdDict objectForKey:@"with_vision"];
        if (visObj && !PAIsStrictJSONBoolean(visObj)) {
            PAFail(outErrorCode, outErrorDetails, @"invalid_parameter", @"'with_vision' must be a JSON boolean");
            return nil;
        }
        return cmd;
    }

    if ([cmd isEqualToString:@"behaviour_event"]) {
        id evObj = [cmdDict objectForKey:@"event"];
        if (![evObj isKindOfClass:[NSString class]] || [(NSString *)evObj length] == 0 || [(NSString *)evObj length] > 64) {
            PAFail(outErrorCode, outErrorDetails, @"invalid_parameter", @"'event' must be a non-empty string");
            return nil;
        }
        return cmd;
    }

    PAFail(outErrorCode, outErrorDetails, @"unknown_command", [NSString stringWithFormat:@"Unknown command '%@'", cmd]);
    return nil;
}
