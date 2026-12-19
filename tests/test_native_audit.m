#import <Foundation/Foundation.h>
#import <objc/runtime.h>
#import <math.h>
#import <string.h>

#import "../PhysicalAgent/PAWakeBlowDetector.h"
#import "../PhysicalAgent/PACommandValidator.h"
#import "../PhysicalAgent/PAEdgeWebSocketClient.h"

@interface PAEdgeWebSocketClient (AuditTesting)
- (void)processReadBufferForGeneration:(NSUInteger)streamGen;
@end

static int g_passCount = 0;
static int g_failCount = 0;

#define ASSERT_TRUE(cond, msg) do { \
    if (cond) { \
        g_passCount++; \
    } else { \
        g_failCount++; \
        fprintf(stderr, "FAIL [%s:%d]: %s\n", __FILE__, __LINE__, (msg)); \
    } \
} while (0)

#define ASSERT_FALSE(cond, msg) ASSERT_TRUE(!(cond), msg)

// ---------------------------------------------------------------------------
// Priority 1: PAWakeBlowDetector Tests (12 cases)
// ---------------------------------------------------------------------------
static void fillSineSamples(int16_t *buf, size_t count, double amp, double freqHz, double sampleRate) {
    for (size_t i = 0; i < count; i++) {
        double v = amp * sin(2.0 * M_PI * freqHz * (double)i / sampleRate);
        if (v > 32767.0) v = 32767.0;
        if (v < -32768.0) v = -32768.0;
        buf[i] = (int16_t)v;
    }
}

static void fillBlowSamples(int16_t *buf, size_t count, int16_t peakAmp) {
    // Low-frequency turbulent wind: mostly positive/negative plateaus with >= 22000 near-clipping
    // and very low zero-crossing ratio (~0.02).
    for (size_t i = 0; i < count; i++) {
        size_t phase = i % 100;
        buf[i] = (phase < 50) ? peakAmp : (int16_t)(-peakAmp);
    }
}

static void testWakeBlowDetector(void) {
    int16_t buf[640];
    PAMicBlowState state;
    PAMicBlowStateReset(&state, 1);

    // 1. Normal speech at high volume (loud sine at ~18000 peak, high SPL but no near-clipping)
    fillSineSamples(buf, 640, 18000.0, 220.0, 16000.0);
    PAMicBlowMetrics speechMetrics = PAMicBlowAnalyzeSamples(buf, 640);
    ASSERT_TRUE(speechMetrics.dbfs >= -13.5f, "loud speech should have high dBFS");
    ASSERT_TRUE(speechMetrics.nearClipRatio < 0.05f, "loud speech should not clip");
    for (int i = 0; i < 6; i++) {
        PAMicBlowDecision d = PAMicBlowEvaluateBuffer(&state, 1, speechMetrics, 10.0 + i * 0.04);
        ASSERT_FALSE(d.isBlowBuffer, "loud speech must not classify as blow");
        ASSERT_FALSE(d.shouldTriggerEvent, "loud speech must not trigger blow event");
        ASSERT_FALSE(d.suppressSpeech, "loud speech must not suppress speech");
    }

    // 2. Genuine sustained microphone blow (4 consecutive blow buffers)
    fillBlowSamples(buf, 640, 28000);
    PAMicBlowMetrics blowMetrics = PAMicBlowAnalyzeSamples(buf, 640);
    ASSERT_TRUE(blowMetrics.dbfs >= -13.5f && blowMetrics.nearClipRatio >= 0.05f && blowMetrics.zcrRatio <= 0.18f,
                "blow metrics must satisfy all three blow thresholds");
    PAMicBlowDecision d1 = PAMicBlowEvaluateBuffer(&state, 1, blowMetrics, 20.00);
    PAMicBlowDecision d2 = PAMicBlowEvaluateBuffer(&state, 1, blowMetrics, 20.04);
    PAMicBlowDecision d3 = PAMicBlowEvaluateBuffer(&state, 1, blowMetrics, 20.08);
    PAMicBlowDecision d4 = PAMicBlowEvaluateBuffer(&state, 1, blowMetrics, 20.12);
    ASSERT_FALSE(d1.shouldTriggerEvent || d2.shouldTriggerEvent || d3.shouldTriggerEvent,
                 "fewer than 4 blow buffers must not trigger");
    ASSERT_TRUE(d4.shouldTriggerEvent && d4.suppressSpeech && d4.shouldClearRing,
                "4th blow buffer must trigger event, suppress speech, and clear ring");

    // 3. Single transient pop must not trigger sustained blow
    PAMicBlowState popState;
    PAMicBlowStateReset(&popState, 1);
    PAMicBlowDecision popDec = PAMicBlowEvaluateBuffer(&popState, 1, blowMetrics, 30.0);
    ASSERT_FALSE(popDec.shouldTriggerEvent, "single pop must not trigger sustained blow");
    PAMicBlowDecision afterPop = PAMicBlowEvaluateBuffer(&popState, 1, speechMetrics, 30.04);
    ASSERT_FALSE(afterPop.shouldTriggerEvent, "speech after single pop resets streak");
    ASSERT_TRUE(popState.streak == 0, "streak resets after non-blow buffer");

    // 4 & 5 & 6. Continuous wind during cooldown/rearm must suppress speech, clear ring, and NOT retrigger
    PAMicBlowDecision cont1 = PAMicBlowEvaluateBuffer(&state, 1, blowMetrics, 21.00);
    ASSERT_TRUE(cont1.suppressSpeech && cont1.shouldClearRing && !cont1.shouldTriggerEvent,
                "continuous wind while needing rearm suppresses speech, clears ring, does not retrigger");
    PAMicBlowDecision cont2 = PAMicBlowEvaluateBuffer(&state, 1, blowMetrics, 29.50);
    ASSERT_TRUE(cont2.suppressSpeech && cont2.shouldClearRing && !cont2.shouldTriggerEvent,
                "continuous wind even past 8s must still wait for rearm");

    // 7. Rearm after non-blow condition, then cooldown check
    fillSineSamples(buf, 640, 2000.0, 250.0, 16000.0);
    PAMicBlowMetrics quietMetrics = PAMicBlowAnalyzeSamples(buf, 640);
    PAMicBlowDecision rearmDec = PAMicBlowEvaluateBuffer(&state, 1, quietMetrics, 29.60);
    ASSERT_FALSE(rearmDec.isBlowBuffer || rearmDec.suppressSpeech, "quiet buffer rearms detector");
    ASSERT_FALSE(state.needsRearm, "needsRearm must clear after non-blow buffer");

    // Trigger again after >= 8.0s cooldown from lastDetectTime (20.12)
    for (int i = 0; i < 3; i++) {
        PAMicBlowEvaluateBuffer(&state, 1, blowMetrics, 29.70 + i * 0.04);
    }
    PAMicBlowDecision retriggerDec = PAMicBlowEvaluateBuffer(&state, 1, blowMetrics, 29.82);
    ASSERT_TRUE(retriggerDec.shouldTriggerEvent, "rearmed blow after 8s cooldown should trigger again");

    // 8 & 9 & 10. Start/stop listener & generation change resets detector state
    PAMicBlowState genState;
    PAMicBlowStateReset(&genState, 5);
    PAMicBlowEvaluateBuffer(&genState, 5, blowMetrics, 40.0);
    PAMicBlowEvaluateBuffer(&genState, 5, blowMetrics, 40.04);
    ASSERT_TRUE(genState.streak == 2, "streak advances to 2 on gen 5");
    // New generation 6 arrives without explicit reset -> must reset automatically
    PAMicBlowDecision genDec = PAMicBlowEvaluateBuffer(&genState, 6, blowMetrics, 40.08);
    ASSERT_FALSE(genDec.shouldTriggerEvent, "new generation must not inherit old streak");
    ASSERT_TRUE(genState.generation == 6 && genState.streak == 1, "generation transition resets streak to 1");
    PAMicBlowStateReset(&genState, 7);
    ASSERT_TRUE(genState.generation == 7 && genState.streak == 0 && !genState.needsRearm && genState.lastDetectTime == 0.0,
                "explicit reset clears all detector state");

    // 10b. Listener restart via PAMicBlowStateResetGeneration preserves 8s cooldown
    PAMicBlowState restartState;
    PAMicBlowStateReset(&restartState, 1);
    for (int i = 0; i < 4; i++) {
        PAMicBlowEvaluateBuffer(&restartState, 1, blowMetrics, 60.0 + i * 0.04);
    }
    PAMicBlowStateResetGeneration(&restartState, 2);
    PAMicBlowDecision quickRestartDec = { false, false, false, false };
    for (int i = 0; i < 4; i++) {
        quickRestartDec = PAMicBlowEvaluateBuffer(&restartState, 2, blowMetrics, 62.0 + i * 0.04);
    }
    ASSERT_FALSE(quickRestartDec.shouldTriggerEvent, "listener restart within 8s must preserve cooldown");

    // 11. Multiple instances do not share state
    PAMicBlowState instA, instB;
    PAMicBlowStateReset(&instA, 1);
    PAMicBlowStateReset(&instB, 1);
    PAMicBlowEvaluateBuffer(&instA, 1, blowMetrics, 50.0);
    PAMicBlowEvaluateBuffer(&instA, 1, blowMetrics, 50.04);
    ASSERT_TRUE(instA.streak == 2 && instB.streak == 0, "separate instances must not share state");

    // 12. Genuine speech immediately after blow + rearm is captured normally
    PAMicBlowDecision postSpeech = PAMicBlowEvaluateBuffer(&state, 1, quietMetrics, 30.0);
    ASSERT_FALSE(postSpeech.suppressSpeech || postSpeech.shouldClearRing,
                 "speech after blow + rearm passes through normally");
}

// ---------------------------------------------------------------------------
// Priority 3: PAEdgeWebSocketClient RFC 6455 Parser Tests
// ---------------------------------------------------------------------------
@interface AuditWSDelegate : NSObject <PAEdgeWebSocketClientDelegate>
@property (nonatomic, retain) NSMutableArray *messages;
@property (nonatomic, retain) NSMutableArray *errors;
@end

@implementation AuditWSDelegate
- (id)init {
    self = [super init];
    if (self) {
        _messages = [[NSMutableArray alloc] init];
        _errors = [[NSMutableArray alloc] init];
    }
    return self;
}
- (void)dealloc {
    [_messages release];
    [_errors release];
    [super dealloc];
}
- (void)edgeWebSocket:(PAEdgeWebSocketClient *)client didReceiveJSON:(NSDictionary *)json {
    if (json) [_messages addObject:json];
}
- (void)edgeWebSocket:(PAEdgeWebSocketClient *)client didDisconnectWithError:(NSError *)error {
    if (error) [_errors addObject:error];
}
@end

static void setBoolIvar(id obj, const char *name, BOOL val) {
    Ivar ivar = class_getInstanceVariable([obj class], name);
    if (ivar) {
        ptrdiff_t offset = ivar_getOffset(ivar);
        unsigned char *ptr = (unsigned char *)obj + offset;
        *ptr = val ? 1 : 0;
    }
}

static void setUIntIvar(id obj, const char *name, NSUInteger val) {
    Ivar ivar = class_getInstanceVariable([obj class], name);
    if (ivar) {
        ptrdiff_t offset = ivar_getOffset(ivar);
        NSUInteger *ptr = (NSUInteger *)((unsigned char *)obj + offset);
        *ptr = val;
    }
}

static void setUint8Ivar(id obj, const char *name, uint8_t val) {
    Ivar ivar = class_getInstanceVariable([obj class], name);
    if (ivar) {
        ptrdiff_t offset = ivar_getOffset(ivar);
        uint8_t *ptr = (uint8_t *)obj + offset;
        *ptr = val;
    }
}

static NSMutableData *getReadBuffer(PAEdgeWebSocketClient *client) {
    id val = nil;
    object_getInstanceVariable(client, "_readBuffer", (void **)&val);
    return (NSMutableData *)val;
}

static NSMutableData *getFragmentBuffer(PAEdgeWebSocketClient *client) {
    id val = nil;
    object_getInstanceVariable(client, "_fragmentBuffer", (void **)&val);
    return (NSMutableData *)val;
}

static PAEdgeWebSocketClient *makeReadyWSClient(AuditWSDelegate *del) {
    PAEdgeWebSocketClient *client = [[PAEdgeWebSocketClient alloc] init];
    client.delegate = del;
    setBoolIvar(client, "_handshakeComplete", YES);
    setBoolIvar(client, "_isConnected", YES);
    setUIntIvar(client, "_connectionGen", 1);
    setUIntIvar(client, "_activeStreamGen", 1);
    return client;
}

static NSData *buildServerFrame(uint8_t firstByte, BOOL masked, NSData *payload) {
    NSMutableData *frame = [NSMutableData data];
    [frame appendBytes:&firstByte length:1];
    NSUInteger len = payload ? [payload length] : 0;
    uint8_t maskBit = masked ? 0x80 : 0x00;
    if (len < 126) {
        uint8_t b = (uint8_t)(maskBit | (uint8_t)len);
        [frame appendBytes:&b length:1];
    } else if (len <= 0xFFFF) {
        uint8_t b = (uint8_t)(maskBit | 126);
        uint8_t ext[2] = { (uint8_t)((len >> 8) & 0xFF), (uint8_t)(len & 0xFF) };
        [frame appendBytes:&b length:1];
        [frame appendBytes:ext length:2];
    } else {
        uint8_t b = (uint8_t)(maskBit | 127);
        uint8_t ext[8] = {0};
        uint64_t l64 = (uint64_t)len;
        for (int i = 7; i >= 0; i--) {
            ext[i] = (uint8_t)(l64 & 0xFF);
            l64 >>= 8;
        }
        [frame appendBytes:&b length:1];
        [frame appendBytes:ext length:8];
    }
    if (masked) {
        uint8_t mkey[4] = {0x11, 0x22, 0x33, 0x44};
        [frame appendBytes:mkey length:4];
        const uint8_t *p = (const uint8_t *)[payload bytes];
        for (NSUInteger i = 0; i < len; i++) {
            uint8_t x = p[i] ^ mkey[i % 4];
            [frame appendBytes:&x length:1];
        }
    } else if (len > 0) {
        [frame appendData:payload];
    }
    return frame;
}

static void testWebSocketParser(void) {
    // 1. Valid unmasked text frame with JSON
    {
        AuditWSDelegate *del = [[AuditWSDelegate alloc] init];
        PAEdgeWebSocketClient *c = makeReadyWSClient(del);
        NSData *payload = [@"{\"type\":\"pong\"}" dataUsingEncoding:NSUTF8StringEncoding];
        [getReadBuffer(c) appendData:buildServerFrame(0x81, NO, payload)];
        [c processReadBufferForGeneration:1];
        CFRunLoopRunInMode(kCFRunLoopDefaultMode, 0.05, false);
        ASSERT_TRUE([del.messages count] == 1 && [[[del.messages objectAtIndex:0] objectForKey:@"type"] isEqualToString:@"pong"],
                    "valid unmasked JSON text frame should be delivered");
        [c release];
        [del release];
    }

    // 2. Masked server frame must be rejected
    {
        AuditWSDelegate *del = [[AuditWSDelegate alloc] init];
        PAEdgeWebSocketClient *c = makeReadyWSClient(del);
        NSData *payload = [@"{\"type\":\"pong\"}" dataUsingEncoding:NSUTF8StringEncoding];
        [getReadBuffer(c) appendData:buildServerFrame(0x81, YES, payload)];
        [c processReadBufferForGeneration:1];
        ASSERT_TRUE([del.messages count] == 0 && !c.isConnected, "masked server frame must disconnect and not deliver");
        [c release];
        [del release];
    }

    // 3. Non-zero RSV bits must be rejected
    {
        AuditWSDelegate *del = [[AuditWSDelegate alloc] init];
        PAEdgeWebSocketClient *c = makeReadyWSClient(del);
        NSData *payload = [@"{\"type\":\"pong\"}" dataUsingEncoding:NSUTF8StringEncoding];
        [getReadBuffer(c) appendData:buildServerFrame(0xC1, NO, payload)]; // RSV1=1
        [c processReadBufferForGeneration:1];
        ASSERT_TRUE([del.messages count] == 0 && !c.isConnected, "RSV1 set must be rejected");
        [c release];
        [del release];
    }

    // 4. Invalid opcode (0x3) must be rejected
    {
        AuditWSDelegate *del = [[AuditWSDelegate alloc] init];
        PAEdgeWebSocketClient *c = makeReadyWSClient(del);
        [getReadBuffer(c) appendData:buildServerFrame(0x83, NO, [@"hi" dataUsingEncoding:NSUTF8StringEncoding])];
        [c processReadBufferForGeneration:1];
        ASSERT_TRUE(!c.isConnected, "reserved opcode 0x3 must be rejected");
        [c release];
        [del release];
    }

    // 5. Fragmented control frame (FIN=0, opcode=0x9 ping) must be rejected
    {
        AuditWSDelegate *del = [[AuditWSDelegate alloc] init];
        PAEdgeWebSocketClient *c = makeReadyWSClient(del);
        [getReadBuffer(c) appendData:buildServerFrame(0x09, NO, [@"p" dataUsingEncoding:NSUTF8StringEncoding])];
        [c processReadBufferForGeneration:1];
        ASSERT_TRUE(!c.isConnected, "fragmented control frame must be rejected");
        [c release];
        [del release];
    }

    // 6. Control frame > 125 bytes must be rejected
    {
        AuditWSDelegate *del = [[AuditWSDelegate alloc] init];
        PAEdgeWebSocketClient *c = makeReadyWSClient(del);
        NSMutableData *big = [NSMutableData dataWithLength:126];
        [getReadBuffer(c) appendData:buildServerFrame(0x89, NO, big)];
        [c processReadBufferForGeneration:1];
        ASSERT_TRUE(!c.isConnected, "control frame > 125 bytes must be rejected");
        [c release];
        [del release];
    }

    // 7. Non-minimal 126 length (< 126) must be rejected
    {
        AuditWSDelegate *del = [[AuditWSDelegate alloc] init];
        PAEdgeWebSocketClient *c = makeReadyWSClient(del);
        uint8_t raw[6] = { 0x81, 126, 0x00, 0x02, '{', '}' };
        [getReadBuffer(c) appendBytes:raw length:sizeof(raw)];
        [c processReadBufferForGeneration:1];
        ASSERT_TRUE([del.messages count] == 0 && !c.isConnected, "non-minimal 126 length must be rejected");
        [c release];
        [del release];
    }

    // 8. Non-minimal 127 length (< 65536) must be rejected
    {
        AuditWSDelegate *del = [[AuditWSDelegate alloc] init];
        PAEdgeWebSocketClient *c = makeReadyWSClient(del);
        uint8_t raw[12] = { 0x81, 127, 0,0,0,0,0,0,0,2, '{', '}' };
        [getReadBuffer(c) appendBytes:raw length:sizeof(raw)];
        [c processReadBufferForGeneration:1];
        ASSERT_TRUE([del.messages count] == 0 && !c.isConnected, "non-minimal 127 length must be rejected");
        [c release];
        [del release];
    }

    // 9. Invalid close frame length == 1 and invalid close code (1005) must be rejected
    {
        AuditWSDelegate *del = [[AuditWSDelegate alloc] init];
        PAEdgeWebSocketClient *c = makeReadyWSClient(del);
        uint8_t one = 0x03;
        [getReadBuffer(c) appendData:buildServerFrame(0x88, NO, [NSData dataWithBytes:&one length:1])];
        [c processReadBufferForGeneration:1];
        ASSERT_TRUE(!c.isConnected, "close frame with length 1 must be rejected");
        [c release];
        [del release];
    }
    {
        AuditWSDelegate *del = [[AuditWSDelegate alloc] init];
        PAEdgeWebSocketClient *c = makeReadyWSClient(del);
        uint8_t badCode[2] = { 0x03, 0xED }; // 1005
        [getReadBuffer(c) appendData:buildServerFrame(0x88, NO, [NSData dataWithBytes:badCode length:2])];
        [c processReadBufferForGeneration:1];
        ASSERT_TRUE(!c.isConnected, "close frame with reserved code 1005 must be rejected");
        [c release];
        [del release];
    }

    // 10. Invalid UTF-8 in text frame must be rejected
    {
        AuditWSDelegate *del = [[AuditWSDelegate alloc] init];
        PAEdgeWebSocketClient *c = makeReadyWSClient(del);
        uint8_t badUtf8[4] = { '{', 0xFF, 0xFE, '}' };
        [getReadBuffer(c) appendData:buildServerFrame(0x81, NO, [NSData dataWithBytes:badUtf8 length:4])];
        [c processReadBufferForGeneration:1];
        ASSERT_TRUE([del.messages count] == 0 && !c.isConnected, "invalid UTF-8 text frame must be rejected");
        [c release];
        [del release];
    }

    // 11. Valid fragmented JSON message + interleaved control ping
    {
        AuditWSDelegate *del = [[AuditWSDelegate alloc] init];
        PAEdgeWebSocketClient *c = makeReadyWSClient(del);
        [getReadBuffer(c) appendData:buildServerFrame(0x01, NO, [@"{\"type\":" dataUsingEncoding:NSUTF8StringEncoding])];
        [getReadBuffer(c) appendData:buildServerFrame(0x8A, NO, [@"" dataUsingEncoding:NSUTF8StringEncoding])]; // unsolicited pong allowed between fragments
        [getReadBuffer(c) appendData:buildServerFrame(0x80, NO, [@"\"frag\"}" dataUsingEncoding:NSUTF8StringEncoding])];
        [c processReadBufferForGeneration:1];
        CFRunLoopRunInMode(kCFRunLoopDefaultMode, 0.05, false);
        ASSERT_TRUE([del.messages count] == 1 && [[[del.messages objectAtIndex:0] objectForKey:@"type"] isEqualToString:@"frag"],
                    "valid fragmented JSON message should reassemble and deliver");
        [c release];
        [del release];
    }

    // 12. Interleaved data frame during fragmentation must be rejected
    {
        AuditWSDelegate *del = [[AuditWSDelegate alloc] init];
        PAEdgeWebSocketClient *c = makeReadyWSClient(del);
        [getReadBuffer(c) appendData:buildServerFrame(0x01, NO, [@"{\"a\":" dataUsingEncoding:NSUTF8StringEncoding])];
        [getReadBuffer(c) appendData:buildServerFrame(0x81, NO, [@"{}" dataUsingEncoding:NSUTF8StringEncoding])];
        [c processReadBufferForGeneration:1];
        ASSERT_TRUE([del.messages count] == 0 && !c.isConnected, "interleaved data frame must be rejected");
        [c release];
        [del release];
    }

    // 13. Stale stream generation callback must be ignored
    {
        AuditWSDelegate *del = [[AuditWSDelegate alloc] init];
        PAEdgeWebSocketClient *c = makeReadyWSClient(del);
        [getReadBuffer(c) appendData:buildServerFrame(0x81, NO, [@"{\"type\":\"stale\"}" dataUsingEncoding:NSUTF8StringEncoding])];
        [c processReadBufferForGeneration:999]; // mismatched gen
        CFRunLoopRunInMode(kCFRunLoopDefaultMode, 0.05, false);
        ASSERT_TRUE([del.messages count] == 0, "stale stream generation must not process frames");
        (void)getFragmentBuffer(c);
        (void)setUint8Ivar;
        [c release];
        [del release];
    }
}

// ---------------------------------------------------------------------------
// Priority 4: PACommandValidator Tests
// ---------------------------------------------------------------------------
static void testCommandValidator(void) {
    NSString *err = nil;
    NSString *details = nil;

    // Valid commands
    ASSERT_TRUE([PAValidateCommandPayload(@{@"command": @"ping"}, &err, &details) isEqualToString:@"ping"], "ping valid");
    ASSERT_TRUE([PAValidateCommandPayload(@{@"command": @"expression", @"name": @"happy"}, &err, &details) isEqualToString:@"expression"], "expression valid");
    ASSERT_TRUE([PAValidateCommandPayload(@{@"command": @"expression", @"name": @"sad_down"}, &err, &details) isEqualToString:@"expression"], "expression sad_down valid");
    ASSERT_TRUE([PAValidateCommandPayload(@{@"command": @"expression", @"name": @"glance_left"}, &err, &details) isEqualToString:@"expression"], "expression glance_left valid");
    ASSERT_TRUE([PAValidateCommandPayload(@{@"command": @"orientation"}, &err, &details) isEqualToString:@"orientation"], "orientation omitted valid");
    NSMutableArray *eye25 = [NSMutableArray arrayWithCapacity:25];
    for (int i = 0; i < 25; i++) [eye25 addObject:@(0.5)];
    ASSERT_TRUE([PAValidateCommandPayload(@{@"command": @"procedural_eye_params", @"left": eye25}, &err, &details) isEqualToString:@"procedural_eye_params"], "single-eye 25-element update valid");
    ASSERT_TRUE(PAValidateCommandPayload(@{@"command": @"procedural_eye_params", @"left": @[@1.0, @0.5]}, &err, &details) == nil, "short eye array (<25) rejected");
    ASSERT_TRUE([PAValidateCommandPayload(@{@"command": @"edge_voice_turn", @"duration": @0}, &err, &details) isEqualToString:@"edge_voice_turn"], "edge_voice_turn duration=0 VAD valid");
    ASSERT_TRUE([PAValidateCommandPayload(@{@"command": @"sound", @"name": @"tink"}, &err, &details) isEqualToString:@"sound"], "sound valid");
    ASSERT_TRUE([PAValidateCommandPayload(@{@"command": @"snapshot", @"camera": @"front"}, &err, &details) isEqualToString:@"snapshot"], "snapshot valid");
    ASSERT_TRUE([PAValidateCommandPayload(@{@"command": @"torch", @"enable": @YES}, &err, &details) isEqualToString:@"torch"], "torch valid");
    ASSERT_TRUE([PAValidateCommandPayload(@{@"command": @"edge_connect", @"url": @"wss://tars.example.workers.dev/ws"}, &err, &details) isEqualToString:@"edge_connect"], "edge_connect wss valid");
    ASSERT_TRUE([PAValidateCommandPayload(@{@"command": @"play_audio", @"path": @"/tmp/tts_reply.wav"}, &err, &details) isEqualToString:@"play_audio"], "play_audio valid");

    // Malformed / invalid commands
    ASSERT_TRUE(PAValidateCommandPayload(@{@"command": @123}, &err, &details) == nil, "non-string command rejected");
    ASSERT_TRUE(PAValidateCommandPayload(@{@"command": @"ping", @"token": @123}, &err, &details) == nil, "non-string token rejected");
    ASSERT_TRUE(PAValidateCommandPayload(@{@"command": @"expression", @"name": @99}, &err, &details) == nil, "non-string expression name rejected");
    ASSERT_TRUE(PAValidateCommandPayload(@{@"command": @"expression", @"name": @"evil_mode"}, &err, &details) == nil, "unknown expression name rejected");
    ASSERT_TRUE(PAValidateCommandPayload(@{@"command": @"sound", @"name": @"rm_rf"}, &err, &details) == nil, "unknown sound name rejected");
    ASSERT_TRUE(PAValidateCommandPayload(@{@"command": @"snapshot", @"camera": @"left"}, &err, &details) == nil, "invalid camera rejected");
    ASSERT_TRUE(PAValidateCommandPayload(@{@"command": @"torch", @"enable": @"true"}, &err, &details) == nil, "string torch.enable rejected");
    ASSERT_TRUE(PAValidateCommandPayload(@{@"command": @"set_proximity_mode", @"mode": @1.5}, &err, &details) == nil, "fractional set_proximity_mode rejected");
    ASSERT_TRUE(PAValidateCommandPayload(@{@"command": @"brightness", @"level": @5.0}, &err, &details) == nil, "out-of-range brightness.level rejected");
    ASSERT_TRUE(PAValidateCommandPayload(@{@"command": @"brightness", @"level": [NSDecimalNumber notANumber]}, &err, &details) == nil, "NaN brightness.level rejected");
    ASSERT_TRUE(PAValidateCommandPayload(@{@"command": @"play_audio", @"path": @"/tmp/../etc/passwd"}, &err, &details) == nil, "path traversal rejected");
    ASSERT_TRUE(PAValidateCommandPayload(@{@"command": @"play_audio", @"path": @"/etc/passwd"}, &err, &details) == nil, "non-tmp path rejected");
    ASSERT_TRUE(PAValidateCommandPayload(@{@"command": @"edge_connect", @"url": @"ws://127.0.0.1:8787/ws"}, &err, &details) == nil, "insecure ws:// rejected");
    ASSERT_TRUE(PAValidateCommandPayload(@{@"command": @"edge_set_voice", @"speaker": @"bad_speaker"}, &err, &details) == nil, "unknown speaker rejected");
    ASSERT_TRUE(PAValidateCommandPayload(@{@"command": @"behaviour_event", @"event": @123}, &err, &details) == nil, "non-string behaviour_event rejected");
    ASSERT_TRUE(PAValidateCommandPayload(@{@"command": @"drop_table"}, &err, &details) == nil, "unknown command rejected");

    // NSJSONSerialization round-trip verification for JSON booleans vs numbers
    NSDictionary *parsedBool = [NSJSONSerialization JSONObjectWithData:[@"{\"command\":\"torch\",\"enable\":true}" dataUsingEncoding:NSUTF8StringEncoding] options:0 error:nil];
    NSDictionary *parsedNum = [NSJSONSerialization JSONObjectWithData:[@"{\"command\":\"torch\",\"enable\":1}" dataUsingEncoding:NSUTF8StringEncoding] options:0 error:nil];
    ASSERT_TRUE([PAValidateCommandPayload(parsedBool, &err, &details) isEqualToString:@"torch"], "NSJSONSerialization boolean true accepted");
    ASSERT_TRUE(PAValidateCommandPayload(parsedNum, &err, &details) == nil, "NSJSONSerialization number 1 rejected as boolean");
}

int main(int argc, const char *argv[]) {
    (void)argc;
    (void)argv;
    NSAutoreleasePool *pool = [[NSAutoreleasePool alloc] init];
    testWakeBlowDetector();
    testWebSocketParser();
    testCommandValidator();
    [pool drain];

    printf("Native Audit Tests: %d passed, %d failed\n", g_passCount, g_failCount);
    return g_failCount == 0 ? 0 : 1;
}
