#import <Foundation/Foundation.h>
#import <objc/runtime.h>
#import <math.h>
#import <string.h>

#import "../PhysicalAgent/PAWakeBlowDetector.h"
#import "../PhysicalAgent/PACommandValidator.h"
#import "../PhysicalAgent/PAEdgeWebSocketClient.h"
#import "../PhysicalAgent/PAHudLayoutPolicy.h"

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

// ---------------------------------------------------------------------------
// Priority 5: PAWakeSpeechGate Tests (12 deterministic scenarios)
// ---------------------------------------------------------------------------
static PAMicBlowMetrics makeGateMetrics(float dbfs, float zcrRatio) {
    PAMicBlowMetrics m = { dbfs, 0.0f, zcrRatio };
    return m;
}

static void testWakeSpeechGate(void) {
    const uint32_t bufSamples = 1600;
    const uint32_t minSamples = 4800;
    const uint32_t minStreak = kWakeMinConsecutiveSpeechBuffers;
    const float holdDB = -38.0f;
    const char *reason = NULL;

    // 1. Single impulse followed by silence
    {
        PAWakeSpeechGateState s;
        PAWakeSpeechGateOnset(&s, makeGateMetrics(-14.0f, 0.12f), bufSamples);
        for (int i = 0; i < 10; i++) {
            PAWakeSpeechGateStep(&s, makeGateMetrics(-54.0f, 0.15f), holdDB, bufSamples);
        }
        ASSERT_FALSE(PAWakeSpeechGateShouldAccept(&s, minSamples, minStreak, &reason),
                     "1. single impulse followed by silence must be rejected");
        ASSERT_TRUE(strcmp(reason, "short_duration_and_low_streak") == 0,
                    "1. rejection reason should note short duration and low streak");
    }

    // 2. Impulse followed by reverberation (reverb decays below hold or lasts < 3 consecutive)
    {
        PAWakeSpeechGateState s;
        PAWakeSpeechGateOnset(&s, makeGateMetrics(-15.0f, 0.08f), bufSamples);
        PAWakeSpeechGateStep(&s, makeGateMetrics(-32.0f, 0.09f), holdDB, bufSamples);
        PAWakeSpeechGateStep(&s, makeGateMetrics(-40.0f, 0.10f), holdDB, bufSamples);
        PAWakeSpeechGateStep(&s, makeGateMetrics(-37.0f, 0.02f), holdDB, bufSamples);
        ASSERT_FALSE(PAWakeSpeechGateShouldAccept(&s, minSamples, minStreak, &reason),
                     "2. impulse plus brief reverb must be rejected");
        ASSERT_TRUE(s.maxConsecutiveSpeechBuffers == 2,
                    "2. max consecutive streak must remain 2");
    }

    // 3. Three separate taps within one second (4800 samples total, non-consecutive)
    {
        PAWakeSpeechGateState s;
        PAWakeSpeechGateOnset(&s, makeGateMetrics(-18.0f, 0.10f), bufSamples);
        PAWakeSpeechGateStep(&s, makeGateMetrics(-52.0f, 0.15f), holdDB, bufSamples);
        PAWakeSpeechGateStep(&s, makeGateMetrics(-18.0f, 0.10f), holdDB, bufSamples);
        PAWakeSpeechGateStep(&s, makeGateMetrics(-52.0f, 0.15f), holdDB, bufSamples);
        PAWakeSpeechGateStep(&s, makeGateMetrics(-18.0f, 0.10f), holdDB, bufSamples);
        ASSERT_TRUE(s.activeVoiceSamples == 4800, "3. three taps accumulate 4800 active samples");
        ASSERT_TRUE(s.maxConsecutiveSpeechBuffers == 1, "3. three separated taps have maxStreak=1");
        ASSERT_FALSE(PAWakeSpeechGateShouldAccept(&s, minSamples, minStreak, &reason),
                     "3. three separate taps must be rejected");
        ASSERT_TRUE(strcmp(reason, "insufficient_consecutive_speech") == 0,
                    "3. rejection reason should be insufficient_consecutive_speech");
    }

    // 4. Low-ZCR desk rumble (tested via PAMicBlowAnalyzeSamples + gate)
    {
        int16_t rumbleBuf[1600];
        fillSineSamples(rumbleBuf, 1600, 12000.0, 90.0, 16000.0); // zcrRatio ~ 0.011 < 0.025
        PAMicBlowMetrics rumbleMetrics = PAMicBlowAnalyzeSamples(rumbleBuf, 1600);
        ASSERT_TRUE(rumbleMetrics.zcrRatio < kWakeSpeechZcrMin,
                    "4. 90 Hz rumble must fall below kWakeSpeechZcrMin");
        PAWakeSpeechGateState s;
        PAWakeSpeechGateOnset(&s, rumbleMetrics, bufSamples);
        for (int i = 0; i < 4; i++) {
            PAWakeSpeechGateStep(&s, rumbleMetrics, holdDB, bufSamples);
        }
        ASSERT_TRUE(s.maxConsecutiveSpeechBuffers == 0, "4. low-ZCR rumble builds 0 speech streak");
        ASSERT_FALSE(PAWakeSpeechGateShouldAccept(&s, minSamples, minStreak, &reason),
                     "4. low-ZCR desk rumble must be rejected");
    }

    // 5. High-ZCR finger snap (tested via PAMicBlowAnalyzeSamples + gate)
    {
        int16_t snapBuf[1600];
        fillSineSamples(snapBuf, 1600, 12000.0, 4800.0, 16000.0); // zcrRatio ~ 0.60 > 0.42
        PAMicBlowMetrics snapMetrics = PAMicBlowAnalyzeSamples(snapBuf, 1600);
        ASSERT_TRUE(snapMetrics.zcrRatio > kWakeSpeechZcrMax,
                    "5. 4.8 kHz snap must exceed kWakeSpeechZcrMax");
        PAWakeSpeechGateState s;
        PAWakeSpeechGateOnset(&s, snapMetrics, bufSamples);
        for (int i = 0; i < 3; i++) {
            PAWakeSpeechGateStep(&s, snapMetrics, holdDB, bufSamples);
        }
        ASSERT_TRUE(s.maxConsecutiveSpeechBuffers == 0, "5. high-ZCR snap builds 0 speech streak");
        ASSERT_FALSE(PAWakeSpeechGateShouldAccept(&s, minSamples, minStreak, &reason),
                     "5. high-ZCR finger snap must be rejected");
    }

    // 6. Continuous synthetic speech (400 Hz voiced envelope via PAMicBlowAnalyzeSamples)
    {
        int16_t speechBuf[1600];
        fillSineSamples(speechBuf, 1600, 9000.0, 400.0, 16000.0); // zcrRatio ~ 0.05 in [0.025, 0.42]
        PAMicBlowMetrics speechMetrics = PAMicBlowAnalyzeSamples(speechBuf, 1600);
        ASSERT_TRUE(speechMetrics.zcrRatio >= kWakeSpeechZcrMin && speechMetrics.zcrRatio <= kWakeSpeechZcrMax,
                    "6. 400 Hz synthetic speech must fall inside ZCR band");
        PAWakeSpeechGateState s;
        PAWakeSpeechGateOnset(&s, speechMetrics, bufSamples);
        PAWakeSpeechGateStep(&s, speechMetrics, holdDB, bufSamples);
        PAWakeSpeechGateStep(&s, speechMetrics, holdDB, bufSamples);
        PAWakeSpeechGateStep(&s, speechMetrics, holdDB, bufSamples);
        ASSERT_TRUE(PAWakeSpeechGateShouldAccept(&s, minSamples, minStreak, &reason),
                    "6. continuous synthetic speech must be accepted");
        ASSERT_TRUE(s.maxConsecutiveSpeechBuffers == 4, "6. continuous speech maxStreak=4");
    }

    // 7. Speech interrupted by a short pause ("Hey" ... "TARS")
    {
        PAWakeSpeechGateState s;
        PAWakeSpeechGateOnset(&s, makeGateMetrics(-22.0f, 0.14f), bufSamples);
        PAWakeSpeechGateStep(&s, makeGateMetrics(-20.0f, 0.16f), holdDB, bufSamples); // "Hey" (2)
        PAWakeSpeechGateStep(&s, makeGateMetrics(-52.0f, 0.15f), holdDB, bufSamples); // 100ms pause (resets)
        PAWakeSpeechGateStep(&s, makeGateMetrics(-52.0f, 0.15f), holdDB, bufSamples); // 200ms pause
        PAWakeSpeechGateStep(&s, makeGateMetrics(-21.0f, 0.11f), holdDB, bufSamples); // "TA-" (1)
        PAWakeSpeechGateStep(&s, makeGateMetrics(-19.0f, 0.13f), holdDB, bufSamples); // "-AR-" (2)
        PAWakeSpeechGateStep(&s, makeGateMetrics(-23.0f, 0.18f), holdDB, bufSamples); // "-RS" (3)
        ASSERT_TRUE(s.maxConsecutiveSpeechBuffers == 3, "7. second word reaches consecutive streak 3");
        ASSERT_TRUE(PAWakeSpeechGateShouldAccept(&s, minSamples, minStreak, &reason),
                    "7. speech with short pause between words must be accepted");
    }

    // 8. Breath-like onset followed by voiced speech
    {
        PAWakeSpeechGateState s;
        PAWakeSpeechGateOnset(&s, makeGateMetrics(-26.0f, 0.55f), bufSamples); // breathy "H" onset
        ASSERT_TRUE(s.consecutiveSpeechBuffers == 0, "8. breathy onset starts with streak=0");
        PAWakeSpeechGateStep(&s, makeGateMetrics(-20.0f, 0.11f), holdDB, bufSamples);
        PAWakeSpeechGateStep(&s, makeGateMetrics(-19.0f, 0.12f), holdDB, bufSamples);
        PAWakeSpeechGateStep(&s, makeGateMetrics(-21.0f, 0.13f), holdDB, bufSamples);
        ASSERT_TRUE(PAWakeSpeechGateShouldAccept(&s, minSamples, minStreak, &reason),
                    "8. breath-like onset followed by 3 voiced buffers must be accepted");
    }

    // 9. High-ZCR sibilant after qualifying voiced speech
    {
        PAWakeSpeechGateState s;
        PAWakeSpeechGateOnset(&s, makeGateMetrics(-20.0f, 0.11f), bufSamples);
        PAWakeSpeechGateStep(&s, makeGateMetrics(-19.0f, 0.12f), holdDB, bufSamples);
        PAWakeSpeechGateStep(&s, makeGateMetrics(-20.0f, 0.14f), holdDB, bufSamples);
        PAWakeSpeechGateStepResult sib1 = PAWakeSpeechGateStep(&s, makeGateMetrics(-28.0f, 0.62f), holdDB, bufSamples);
        PAWakeSpeechGateStepResult sib2 = PAWakeSpeechGateStep(&s, makeGateMetrics(-30.0f, 0.65f), holdDB, bufSamples);
        ASSERT_TRUE(sib1.isEnergyActive && sib2.isEnergyActive,
                    "9. sibilants remain energy-active for hangover preservation");
        ASSERT_TRUE(s.consecutiveSpeechBuffers == 0, "9. sibilant resets current streak");
        ASSERT_TRUE(s.maxConsecutiveSpeechBuffers == 3, "9. maxStreak preserved across trailing sibilant");
        ASSERT_TRUE(PAWakeSpeechGateShouldAccept(&s, minSamples, minStreak, &reason),
                    "9. qualifying voiced speech followed by sibilant must be accepted");
    }

    // 10. Recovery after a non-qualifying buffer
    {
        PAWakeSpeechGateState s;
        PAWakeSpeechGateOnset(&s, makeGateMetrics(-20.0f, 0.12f), bufSamples);
        PAWakeSpeechGateStepResult drop = PAWakeSpeechGateStep(&s, makeGateMetrics(-20.0f, 0.70f), holdDB, bufSamples);
        ASSERT_TRUE(drop.consecutiveSpeechBuffers == 0, "10. non-qualifying buffer resets streak to 0");
        PAWakeSpeechGateStep(&s, makeGateMetrics(-21.0f, 0.11f), holdDB, bufSamples);
        PAWakeSpeechGateStep(&s, makeGateMetrics(-22.0f, 0.12f), holdDB, bufSamples);
        PAWakeSpeechGateStep(&s, makeGateMetrics(-21.0f, 0.13f), holdDB, bufSamples);
        ASSERT_TRUE(s.consecutiveSpeechBuffers == 3 && s.maxConsecutiveSpeechBuffers == 3,
                    "10. gate recovers after non-qualifying buffer");
        ASSERT_TRUE(PAWakeSpeechGateShouldAccept(&s, minSamples, minStreak, &reason),
                    "10. recovered speech must be accepted");
    }

    // 11. Correct maximum-streak tracking (peak 4, then gap, then 2)
    {
        PAWakeSpeechGateState s;
        PAWakeSpeechGateOnset(&s, makeGateMetrics(-20.0f, 0.12f), bufSamples);
        PAWakeSpeechGateStep(&s, makeGateMetrics(-19.0f, 0.12f), holdDB, bufSamples);
        PAWakeSpeechGateStep(&s, makeGateMetrics(-18.0f, 0.12f), holdDB, bufSamples);
        PAWakeSpeechGateStep(&s, makeGateMetrics(-20.0f, 0.12f), holdDB, bufSamples);
        PAWakeSpeechGateStep(&s, makeGateMetrics(-55.0f, 0.12f), holdDB, bufSamples);
        PAWakeSpeechGateStep(&s, makeGateMetrics(-22.0f, 0.12f), holdDB, bufSamples);
        PAWakeSpeechGateStep(&s, makeGateMetrics(-23.0f, 0.12f), holdDB, bufSamples);
        ASSERT_TRUE(s.consecutiveSpeechBuffers == 2, "11. current streak reflects trailing 2 buffers");
        ASSERT_TRUE(s.maxConsecutiveSpeechBuffers == 4, "11. max streak retains peak of 4");
        ASSERT_TRUE(fabsf(s.peakDBFS - (-18.0f)) < 0.01f, "11. peakDBFS tracks loudest buffer");
    }

    // 12. Rejection when total duration is sufficient (>= 4800) but maximum streak < 3
    {
        PAWakeSpeechGateState s;
        PAWakeSpeechGateOnset(&s, makeGateMetrics(-22.0f, 0.12f), bufSamples);
        PAWakeSpeechGateStep(&s, makeGateMetrics(-22.0f, 0.12f), holdDB, bufSamples); // streak=2
        PAWakeSpeechGateStep(&s, makeGateMetrics(-55.0f, 0.12f), holdDB, bufSamples); // reset=0
        PAWakeSpeechGateStep(&s, makeGateMetrics(-22.0f, 0.12f), holdDB, bufSamples); // streak=1
        PAWakeSpeechGateStep(&s, makeGateMetrics(-22.0f, 0.12f), holdDB, bufSamples); // streak=2
        ASSERT_TRUE(s.activeVoiceSamples == 6400, "12. activeVoiceSamples=6400 exceeds 4800");
        ASSERT_TRUE(s.maxConsecutiveSpeechBuffers == 2, "12. maxConsecutiveSpeechBuffers=2");
        ASSERT_FALSE(PAWakeSpeechGateShouldAccept(&s, minSamples, minStreak, &reason),
                     "12. sufficient duration with maxStreak < 3 must be rejected");
        ASSERT_TRUE(strcmp(reason, "insufficient_consecutive_speech") == 0,
                    "12. rejection reason must be insufficient_consecutive_speech");
    }
}

// ---------------------------------------------------------------------------
// Priority 6: ObsidianStandby Wake Policy & Late-Response Gate Tests
// ---------------------------------------------------------------------------
static void testStandbyWakePolicy(void) {
    // 1. desk_knock does not request spoken absence_return
    ASSERT_TRUE(PAWakeClassifyIntent("desk_knock") == PAWakeIntentPassive,
                "1. desk_knock must classify as passive");
    ASSERT_FALSE(PAWakeShouldEmitAbsenceReturn(true, PAWakeClassifyIntent("desk_knock"), 5000.0, 100.0, 0.0, kWakeAbsenceMinSeconds, kWakeAbsenceCooldownSeconds),
                 "1. desk_knock must not request absence_return");

    // 2. proximity_hover does not request spoken absence_return
    ASSERT_TRUE(PAWakeClassifyIntent("proximity_hover") == PAWakeIntentPassive,
                "2. proximity_hover must classify as passive");
    ASSERT_FALSE(PAWakeShouldEmitAbsenceReturn(true, PAWakeClassifyIntent("proximity_hover"), 5000.0, 100.0, 0.0, kWakeAbsenceMinSeconds, kWakeAbsenceCooldownSeconds),
                 "2. proximity_hover must not request absence_return");

    // 3. Passive motion / non-user reasons do not request spoken absence_return
    ASSERT_FALSE(PAWakeShouldEmitAbsenceReturn(true, PAWakeClassifyIntent("motion_shake"), 5000.0, 100.0, 0.0, kWakeAbsenceMinSeconds, kWakeAbsenceCooldownSeconds),
                 "3. motion_shake must not request absence_return");
    ASSERT_FALSE(PAWakeShouldEmitAbsenceReturn(true, PAWakeClassifyIntent("mic_blow"), 5000.0, 100.0, 0.0, kWakeAbsenceMinSeconds, kWakeAbsenceCooldownSeconds),
                 "3. mic_blow must not request absence_return");

    // 4. Unknown / NULL / empty wake reasons fail closed
    ASSERT_TRUE(PAWakeClassifyIntent(NULL) == PAWakeIntentPassive, "4. NULL reason fails closed");
    ASSERT_TRUE(PAWakeClassifyIntent("") == PAWakeIntentPassive, "4. empty reason fails closed");
    ASSERT_TRUE(PAWakeClassifyIntent("unknown_sensor") == PAWakeIntentPassive, "4. unknown reason fails closed");
    ASSERT_FALSE(PAWakeShouldEmitAbsenceReturn(true, PAWakeClassifyIntent("unknown_sensor"), 5000.0, 100.0, 0.0, kWakeAbsenceMinSeconds, kWakeAbsenceCooldownSeconds),
                 "4. unknown wake reason must not request absence_return");

    // 5. Intentional screen_touch / foreground after >= 1800s can request absence_return
    ASSERT_TRUE(PAWakeClassifyIntent("screen_touch") == PAWakeIntentIntentional,
                "5. screen_touch must classify as intentional");
    ASSERT_TRUE(PAWakeClassifyIntent("foreground") == PAWakeIntentIntentional,
                "5. foreground must classify as intentional");
    ASSERT_TRUE(PAWakeShouldEmitAbsenceReturn(true, PAWakeClassifyIntent("screen_touch"), 5000.0, 100.0, 0.0, kWakeAbsenceMinSeconds, kWakeAbsenceCooldownSeconds),
                "5. intentional screen_touch after >=1800s requests absence_return");

    // 6. Intentional wake before 1800s does not request absence_return
    ASSERT_FALSE(PAWakeShouldEmitAbsenceReturn(true, PAWakeClassifyIntent("screen_touch"), 1000.0, 100.0, 0.0, kWakeAbsenceMinSeconds, kWakeAbsenceCooldownSeconds),
                 "6. intentional wake before 1800s must not request absence_return");

    // 7. Cooldown blocks repeated absence_return within 1800s
    ASSERT_FALSE(PAWakeShouldEmitAbsenceReturn(true, PAWakeClassifyIntent("screen_touch"), 5000.0, 100.0, 4000.0, kWakeAbsenceMinSeconds, kWakeAbsenceCooldownSeconds),
                 "7. cooldown within 1800s must block repeated absence_return");
    ASSERT_TRUE(PAWakeShouldEmitAbsenceReturn(true, PAWakeClassifyIntent("screen_touch"), 6000.0, 100.0, 4000.0, kWakeAbsenceMinSeconds, kWakeAbsenceCooldownSeconds),
                "7. absence_return allowed again after 1800s cooldown");

    // 8. Non-standby active state does not emit absence_return
    ASSERT_FALSE(PAWakeShouldEmitAbsenceReturn(false, PAWakeClassifyIntent("screen_touch"), 5000.0, 100.0, 0.0, kWakeAbsenceMinSeconds, kWakeAbsenceCooldownSeconds),
                 "8. active->active transition must not emit absence_return");
}

static void testTurnResponseGate(void) {
    PATurnResponseGate gate;
    const char *reason = NULL;
    PATurnResponseGateReset(&gate, 1);

    // 1. Response arriving before timeout plays normally
    PATurnResponseGateOnTurnStart(&gate, 1, "ios-1-1");
    ASSERT_TRUE(PATurnResponseGateShouldAccept(&gate, 1, false, "ios-1-1", &reason),
                "1. timely response for active turn must be accepted");

    // 2. Response arriving after timeout is rejected
    PATurnResponseGateOnTurnStart(&gate, 1, "ios-1-2");
    PATurnResponseGateOnTimeout(&gate);
    ASSERT_FALSE(PATurnResponseGateShouldAccept(&gate, 1, false, "ios-1-2", &reason),
                 "2. response arriving after timeout must be rejected");
    ASSERT_TRUE(strcmp(reason, "no_pending_turn_or_timed_out") == 0,
                "2. rejection reason must indicate timeout/no pending turn");

    // 3. Old response arriving during a newer turn is rejected
    PATurnResponseGateOnTurnStart(&gate, 1, "ios-1-3");
    PATurnResponseGateOnTurnStart(&gate, 1, "ios-1-4");
    ASSERT_FALSE(PATurnResponseGateShouldAccept(&gate, 1, false, "ios-1-3", &reason),
                 "3. older turn_id arriving during newer turn must be rejected");
    ASSERT_TRUE(strcmp(reason, "turn_id_mismatch") == 0,
                "3. rejection reason must be turn_id_mismatch");

    // 5. Valid new response still plays
    ASSERT_TRUE(PATurnResponseGateShouldAccept(&gate, 1, false, "ios-1-4", &reason),
                "5. valid newer turn_id must be accepted");

    // 4. Explicit termination invalidates pending response playback
    PATurnResponseGateOnTurnStart(&gate, 1, "ios-1-5");
    PATurnResponseGateOnExplicitEnd(&gate);
    ASSERT_FALSE(PATurnResponseGateShouldAccept(&gate, 1, false, "ios-1-5", &reason),
                 "4. explicit termination must invalidate pending turn response");

    // 6. Session reconnect invalidates stale responses
    PATurnResponseGateOnTurnStart(&gate, 1, "ios-1-6");
    PATurnResponseGateOnReconnect(&gate, 2);
    ASSERT_FALSE(PATurnResponseGateShouldAccept(&gate, 1, false, "ios-1-6", &reason),
                 "6. response from old sessionGen must be rejected after reconnect");
    ASSERT_TRUE(strcmp(reason, "session_mismatch") == 0,
                "6. rejection reason must be session_mismatch");
}

static void testAmbientIdleDimmingAndContracts(void) {
    // Pure C dimming helper bounds
    float d1 = PAAmbientIdleDimmedBrightness(1.0f);
    float d2 = PAAmbientIdleDimmedBrightness(0.2f);
    float d3 = PAAmbientIdleDimmedBrightness(NAN);
    float d4 = PAAmbientIdleDimmedBrightness(0.0f);
    ASSERT_TRUE(fabsf(d1 - 0.20f) < 0.001f, "1.0 active brightness dims to 0.20");
    ASSERT_TRUE(fabsf(d2 - 0.08f) < 0.001f, "low active brightness clamps to >=0.08");
    ASSERT_TRUE(fabsf(d3 - 0.17f) < 0.001f, "NaN falls back to 0.85 * 0.20 = 0.17");
    ASSERT_TRUE(fabsf(d4 - 0.0f) < 0.001f, "0.0 dark screen remains 0.0 in AmbientIdle");

    // Absence & cooldown constants remain 1800s
    ASSERT_TRUE(fabs(kWakeAbsenceMinSeconds - 1800.0) < 0.001, "absence threshold remains 1800s");
    ASSERT_TRUE(fabs(kWakeAbsenceCooldownSeconds - 1800.0) < 0.001, "cooldown remains 1800s");

    // Source contracts on PhysicalAgent/main.m
    NSError *err = nil;
    NSString *mainSrc = [NSString stringWithContentsOfFile:@"PhysicalAgent/main.m" encoding:NSUTF8StringEncoding error:&err];
    ASSERT_TRUE(mainSrc != nil && err == nil, "main.m readable for contract audit");
    if (mainSrc) {
        ASSERT_TRUE([mainSrc rangeOfString:@"[Touch] touchesBegan"].location == NSNotFound,
                    "temporary [Touch] touchesBegan diagnostic log must be removed");
        ASSERT_TRUE([mainSrc rangeOfString:@"PAAmbientIdleDimmedBrightness(_activeBrightness)"].location != NSNotFound,
                    "AmbientIdle must use UIKit brightness dimming");
        ASSERT_TRUE([mainSrc rangeOfString:@"ApplyDisplayBacklightFactor(0.01f, 0.25f)"].location != NSNotFound,
                    "ObsidianStandby must retain deep standby BackBoard dimming");
        NSRange actRange = [mainSrc rangeOfString:@"newState == MonolithPowerStateActive"];
        NSRange ambRange = [mainSrc rangeOfString:@"newState == MonolithPowerStateAmbientIdle"];
        NSRange obsRange = [mainSrc rangeOfString:@"newState == MonolithPowerStateObsidianStandby"];
        ASSERT_TRUE(actRange.location != NSNotFound && ambRange.location != NSNotFound && obsRange.location != NSNotFound && ambRange.location > actRange.location && obsRange.location > ambRange.location,
                    "Active, AmbientIdle, and ObsidianStandby blocks located");
        if (actRange.location != NSNotFound && ambRange.location > actRange.location) {
            NSString *actBlock = [mainSrc substringWithRange:NSMakeRange(actRange.location, ambRange.location - actRange.location)];
            ASSERT_TRUE([actBlock rangeOfString:@"[UIScreen mainScreen].brightness = _activeBrightness"].location != NSNotFound,
                        "Active transition must restore _activeBrightness");
        }
        if (ambRange.location != NSNotFound && obsRange.location > ambRange.location) {
            NSString *ambBlock = [mainSrc substringWithRange:NSMakeRange(ambRange.location, obsRange.location - ambRange.location)];
            ASSERT_TRUE([ambBlock rangeOfString:@"ApplyDisplayBacklightFactor"].location == NSNotFound,
                        "AmbientIdle must not invoke aggressive BackBoardServices dimming");
        }
        // Check B, I, K, H source contracts
        ASSERT_TRUE([mainSrc rangeOfString:@"hasPrefix:@\"[event:\""].location == NSNotFound,
                    "native must not trust [event: transcript prefix");
        ASSERT_TRUE([mainSrc rangeOfString:@"[json objectForKey:@\"is_event\"]"].location != NSNotFound,
                    "native must check explicit is_event discriminator");
        ASSERT_TRUE([mainSrc rangeOfString:@"PAStagingValidateEdgeConnect"].location != NSNotFound,
                    "staging edge_connect must validate URL and token binding");
        ASSERT_TRUE([mainSrc rangeOfString:@"PATurnResponseGateShouldAcceptTerminal"].location != NSNotFound,
                    "terminal responses must correlate with pending turn");
        ASSERT_TRUE([mainSrc rangeOfString:@"_asyncPrepGen"].location != NSNotFound,
                    "async voice/vision prep must capture operation generation");
        ASSERT_TRUE([mainSrc rangeOfString:@"proactive_event"].location != NSNotFound,
                    "proactive events must not classify as intentional user interaction");
    }

    // A. Staging edge_connect URL + credential binding tests
    const char *stReason = NULL;
    ASSERT_TRUE(PAStagingValidateEdgeConnect("tars-physical-agent-edge-staging.saurabhkumar22-comp.workers.dev",
                                             "tars-physical-agent-edge-staging.saurabhkumar22-comp.workers.dev",
                                             "stg-tok-1", "stg-tok-1", &stReason),
                "A. staging URL + matching staging token accepted");
    ASSERT_FALSE(PAStagingValidateEdgeConnect("tars-physical-agent-edge.saurabhkumar22-comp.workers.dev",
                                              "tars-physical-agent-edge-staging.saurabhkumar22-comp.workers.dev",
                                              "prod-tok", "stg-tok-1", &stReason),
                 "A. production URL supplied to staging build must be rejected");
    ASSERT_TRUE(strcmp(stReason, "staging_url_mismatch") == 0, "A. mismatch reason=staging_url_mismatch");
    ASSERT_FALSE(PAStagingValidateEdgeConnect("tars-physical-agent-edge-staging.saurabhkumar22-comp.workers.dev",
                                              "tars-physical-agent-edge-staging.saurabhkumar22-comp.workers.dev",
                                              "prod-tok", "stg-tok-1", &stReason),
                 "A. caller production token on staging URL must be rejected");
    ASSERT_TRUE(strcmp(stReason, "staging_token_mismatch") == 0, "A. mismatch reason=staging_token_mismatch");
    ASSERT_FALSE(PAStagingValidateEdgeConnect(NULL,
                                              "tars-physical-agent-edge-staging.saurabhkumar22-comp.workers.dev",
                                              NULL, "", &stReason),
                 "A. missing staging token must fail closed");

    // D & J. Terminal correlation and strict ID-less rejection during pending turn
    PATurnResponseGate tg;
    const char *tgReason = NULL;
    PATurnResponseGateReset(&tg, 1);
    PATurnResponseGateOnTurnStart(&tg, 1, "turn-A");
    PATurnResponseGateOnTurnStart(&tg, 1, "turn-B");
    ASSERT_FALSE(PATurnResponseGateShouldAcceptTerminal(&tg, 1, "turn-A", &tgReason),
                 "D. Turn A terminal error must not clear Turn B");
    ASSERT_TRUE(strcmp(tgReason, "turn_id_mismatch") == 0, "D. stale terminal reason=turn_id_mismatch");
    ASSERT_FALSE(PATurnResponseGateShouldAccept(&tg, 1, false, NULL, &tgReason),
                 "J. ID-less reply during pending turn must be rejected");
    ASSERT_TRUE(strcmp(tgReason, "missing_turn_id") == 0, "J. ID-less reason=missing_turn_id");
    ASSERT_TRUE(PATurnResponseGateShouldAccept(&tg, 1, false, "turn-B", &tgReason),
                "D. Turn B remains valid and succeeds");
    ASSERT_FALSE(PATurnResponseGateShouldAcceptTerminal(&tg, 1, "turn-B", &tgReason),
                 "D. duplicate terminal after Turn B consumed must be rejected");

    // M. Mixed energy-active out-of-band ZCR + in-band speech buffer semantics
    {
        PAWakeSpeechGateState ms;
        const char *mReason = NULL;
        PAWakeSpeechGateOnset(&ms, makeGateMetrics(-22.0f, 0.01f), 1600); // out-of-band ZCR onset
        PAWakeSpeechGateStep(&ms, makeGateMetrics(-22.0f, 0.70f), -38.0f, 1600); // out-of-band high ZCR
        PAWakeSpeechGateStep(&ms, makeGateMetrics(-22.0f, 0.70f), -38.0f, 1600); // 4800 energy-active, streak=0
        ASSERT_TRUE(ms.activeVoiceSamples == 4800 && ms.maxConsecutiveSpeechBuffers == 0,
                    "M. activeVoiceSamples tracks energy-active samples while streak stays 0");
        ASSERT_FALSE(PAWakeSpeechGateShouldAccept(&ms, 4800, kWakeMinConsecutiveSpeechBuffers, &mReason),
                     "M. mixed non-speech buffers must still be rejected");
    }
}

static void testHudLayoutAndZenPolicy(void) {
    // 1. Phase 3 Visible Hybrid HUD: Idle keeps top telemetry & bottom status visible; Zen hides ordinary HUD but keeps warnings
    {
        PAHudAlphaState activeIdle = PAComputeHudAlphas(0, false, false, false, false, false, false, false, false, false, false);
        ASSERT_TRUE(activeIdle.statusBarAlpha >= 0.70f && activeIdle.thoughtCardAlpha >= 0.60f,
                    "Phase 3 Active idle keeps top telemetry and bottom status visible");

        PAHudAlphaState zenIdle = PAComputeHudAlphas(0, true, true, false, false, false, false, false, false, false, false);
        ASSERT_TRUE(zenIdle.statusBarAlpha == 0.0f && zenIdle.thoughtCardAlpha == 0.0f,
                    "Zen mode hides ordinary HUD elements in Active idle");

        PAHudAlphaState zenBattery = PAComputeHudAlphas(0, true, false, false, false, false, false, false, false, true, false);
        ASSERT_TRUE(zenBattery.statusBarAlpha > 0.7f && zenBattery.thoughtCardAlpha > 0.9f,
                    "Critical battery warning remains visible in Zen mode");

        PAHudAlphaState zenOffline = PAComputeHudAlphas(0, true, false, false, false, false, false, false, false, false, true);
        ASSERT_TRUE(zenOffline.statusBarAlpha > 0.7f && zenOffline.thoughtCardAlpha > 0.9f,
                    "Connection failure remains visible in Zen mode");

        PAHudAlphaState ambientOffline = PAComputeHudAlphas(1, true, false, false, false, false, false, false, false, false, true);
        ASSERT_TRUE(ambientOffline.statusBarAlpha > 0.5f && ambientOffline.thoughtCardAlpha > 0.6f,
                    "Critical warning remains visible in AmbientIdle even when Zen mode is active");

        PAHudAlphaState standby = PAComputeHudAlphas(2, false, true, false, false, false, false, false, false, true, true);
        ASSERT_TRUE(standby.statusBarAlpha == 0.0f && standby.thoughtCardAlpha == 0.0f,
                    "ObsidianStandby hides all HUD");
    }

    // 2. Wake-listening visual state surfaces prominent thought card (1.0f) during onset before wakeUtteranceInFlight
    {
        PAHudAlphaState wakeOnset = PAComputeHudAlphas(0, false, false, false, false, false, true, false, false, false, false);
        ASSERT_TRUE(wakeOnset.thoughtCardAlpha == 1.0f,
                    "Listening card becomes prominent during wake speech onset");
    }

    // 3. Awaiting-reply timeout returns HUD from prominent (1.0f) to restrained idle (0.65f)
    {
        PAHudAlphaState awaiting = PAComputeHudAlphas(0, false, false, false, false, false, false, true, false, false, false);
        ASSERT_TRUE(awaiting.thoughtCardAlpha == 1.0f,
                    "Awaiting reply keeps status prominent");

        PAHudAlphaState timedOut = PAComputeHudAlphas(0, false, false, false, false, false, false, false, false, false, false);
        ASSERT_TRUE(timedOut.thoughtCardAlpha < 0.70f && timedOut.statusBarAlpha >= 0.70f,
                    "Awaiting-reply timeout resets HUD to restrained visible idle");
    }

    // 4. Circular eye geometry (equal width & height) & 64/76/88pt comparison on 320x480 and 480x320
    {
        PAStageLayoutMetrics p64 = PAComputeStageLayoutMetrics(320.0f, 480.0f, 64.0f, 64.0f, 28.0f);
        PAStageLayoutMetrics p76 = PAComputeStageLayoutMetrics(320.0f, 480.0f, 76.0f, 76.0f, 34.0f);
        PAStageLayoutMetrics p88 = PAComputeStageLayoutMetrics(320.0f, 480.0f, 88.0f, 88.0f, 38.0f);
        PAStageLayoutMetrics l76 = PAComputeStageLayoutMetrics(480.0f, 320.0f, 76.0f, 76.0f, 34.0f);

        ASSERT_TRUE(p76.eyeW == p76.eyeH && l76.eyeW == l76.eyeH,
                    "Circular eyes enforce equal width and height in portrait and landscape");
        ASSERT_TRUE(p76.topClearanceToHud > 100.0f && p76.eyeToWaveformGap >= 14.0f && p76.waveformToCardGap >= 14.0f,
                    "Portrait 76x76 circular eyes have clean clearance to top telemetry, waveform, and bottom status");
        ASSERT_TRUE(l76.topClearanceToHud >= 40.0f && l76.eyeToWaveformGap >= 12.0f && l76.waveformToCardGap >= 10.0f,
                    "Landscape 76x76 circular eyes have zero overlap between telemetry, eyes, waveform, and status");
        ASSERT_TRUE(l76.thoughtCardMaxH >= 70.0f,
                    "Landscape status region retains >= 70pt max height without overlapping waveform");

        PAStageLayoutMetrics smallStage = PAComputeStageLayoutMetrics(320.0f, 220.0f, 76.0f, 76.0f, 34.0f);
        ASSERT_TRUE(smallStage.waveformToCardGap >= kPACardLandscapeGap && smallStage.thoughtCardMaxH <= 10.0f,
                    "Small stage clamps card height to preserve waveformToCardGap >= minCardGap");

        PAStageLayoutMetrics invalidStage = PAComputeStageLayoutMetrics(0.0f, 480.0f, 76.0f, 76.0f, 34.0f);
        ASSERT_TRUE(invalidStage.eyeW == 0.0f && invalidStage.thoughtCardMaxH == 0.0f,
                    "Invalid stage dimensions return zeroed metrics");

        printf("Circular Eye Layout Comparison:\n");
        printf("  Portrait 64x64 (gap 28, totalW=%.1f): leftX=%.1f rightX=%.1f eyeY=%.1f..%.1f topGap=%.1f wave=%.1f..%.1f cardMaxTop=%.1f\n",
               p64.totalW, p64.leftX, p64.rightX, p64.eyeTop, p64.eyeBottom, p64.topClearanceToHud, p64.waveformTop, p64.waveformBottom, p64.thoughtCardMaxTop);
        printf("  Portrait 76x76 (gap 34, totalW=%.1f): leftX=%.1f rightX=%.1f eyeY=%.1f..%.1f topGap=%.1f wave=%.1f..%.1f cardMaxTop=%.1f\n",
               p76.totalW, p76.leftX, p76.rightX, p76.eyeTop, p76.eyeBottom, p76.topClearanceToHud, p76.waveformTop, p76.waveformBottom, p76.thoughtCardMaxTop);
        printf("  Portrait 88x88 (gap 38, totalW=%.1f): leftX=%.1f rightX=%.1f eyeY=%.1f..%.1f topGap=%.1f wave=%.1f..%.1f cardMaxTop=%.1f\n",
               p88.totalW, p88.leftX, p88.rightX, p88.eyeTop, p88.eyeBottom, p88.topClearanceToHud, p88.waveformTop, p88.waveformBottom, p88.thoughtCardMaxTop);
        printf("  Landscape 76x76 (gap 34, totalW=%.1f): leftX=%.1f rightX=%.1f eyeY=%.1f..%.1f topGap=%.1f wave=%.1f..%.1f cardMaxTop=%.1f cardMaxH=%.1f\n",
               l76.totalW, l76.leftX, l76.rightX, l76.eyeTop, l76.eyeBottom, l76.topClearanceToHud, l76.waveformTop, l76.waveformBottom, l76.thoughtCardMaxTop, l76.thoughtCardMaxH);
    }
}

int main(int argc, const char *argv[]) {
    (void)argc;
    (void)argv;
    NSAutoreleasePool *pool = [[NSAutoreleasePool alloc] init];
    testWakeBlowDetector();
    testWebSocketParser();
    testCommandValidator();
    testWakeSpeechGate();
    testStandbyWakePolicy();
    testTurnResponseGate();
    testAmbientIdleDimmingAndContracts();
    testHudLayoutAndZenPolicy();
    [pool drain];

    printf("Native Audit Tests: %d passed, %d failed\n", g_passCount, g_failCount);
    return g_failCount == 0 ? 0 : 1;
}
