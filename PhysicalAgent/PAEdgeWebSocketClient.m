#import "PAEdgeWebSocketClient.h"
#import <dispatch/dispatch.h>
#import <CommonCrypto/CommonDigest.h>
#import <Security/Security.h>

static NSString *const kPAEdgeWSDefaultGUID = @"258EAFA5-E914-47DA-95CA-C5AB0DC85B11";
static const NSUInteger kPAMaxHandshakeHeaderBytes = 16 * 1024;
static const NSUInteger kPAMaxFramePayloadBytes = 4 * 1024 * 1024;
static const NSUInteger kPAMaxWriteBufferBytes = 16 * 1024 * 1024;
static const NSTimeInterval kPAUpgradeTimeoutSeconds = 10.0;

static NSString *PABase64EncodeBytes(const uint8_t *bytes, NSUInteger length) {
    static const char table[] = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/";
    if (!bytes || length == 0) return @"";
    NSUInteger outLen = ((length + 2) / 3) * 4;
    char *out = (char *)malloc(outLen + 1);
    if (!out) return @"";

    NSUInteger i = 0;
    NSUInteger j = 0;
    while (i < length) {
        uint32_t octetA = i < length ? bytes[i++] : 0;
        uint32_t octetB = i < length ? bytes[i++] : 0;
        uint32_t octetC = i < length ? bytes[i++] : 0;
        uint32_t triple = (octetA << 16) | (octetB << 8) | octetC;

        out[j++] = table[(triple >> 18) & 0x3F];
        out[j++] = table[(triple >> 12) & 0x3F];
        out[j++] = table[(triple >> 6) & 0x3F];
        out[j++] = table[triple & 0x3F];
    }

    NSUInteger mod = length % 3;
    if (mod == 1) {
        out[outLen - 1] = '=';
        out[outLen - 2] = '=';
    } else if (mod == 2) {
        out[outLen - 1] = '=';
    }
    out[outLen] = '\0';

    NSString *result = [[[NSString alloc] initWithBytesNoCopy:out length:outLen encoding:NSASCIIStringEncoding freeWhenDone:YES] autorelease];
    return result ? result : @"";
}

static NSData *PABase64DecodeString(NSString *b64String) {
    if (!b64String || [b64String length] == 0) return nil;
    NSData *ascii = [b64String dataUsingEncoding:NSASCIIStringEncoding allowLossyConversion:NO];
    if (!ascii || [ascii length] == 0) return nil;

    const uint8_t *src = (const uint8_t *)[ascii bytes];
    NSUInteger srcLen = [ascii length];
    NSMutableData *out = [NSMutableData dataWithCapacity:(srcLen / 4) * 3];

    uint32_t buf = 0;
    int bits = 0;
    for (NSUInteger i = 0; i < srcLen; i++) {
        uint8_t c = src[i];
        int val = -1;
        if (c >= 'A' && c <= 'Z') val = c - 'A';
        else if (c >= 'a' && c <= 'z') val = c - 'a' + 26;
        else if (c >= '0' && c <= '9') val = c - '0' + 52;
        else if (c == '+') val = 62;
        else if (c == '/') val = 63;
        else if (c == '=') break;
        else if (c == ' ' || c == '\t' || c == '\r' || c == '\n') continue;
        else return nil;

        buf = (buf << 6) | (uint32_t)val;
        bits += 6;
        if (bits >= 8) {
            bits -= 8;
            uint8_t byte = (uint8_t)((buf >> bits) & 0xFF);
            [out appendBytes:&byte length:1];
        }
    }
    return [out length] > 0 ? [[out copy] autorelease] : nil;
}

@interface PAEdgeWebSocketClient () {
    NSInputStream *_inputStream;
    NSOutputStream *_outputStream;
    NSThread *_networkThread;
    NSMutableData *_readBuffer;
    NSMutableData *_writeBuffer;
    NSMutableData *_fragmentBuffer;
    uint8_t _fragmentOpcode;
    BOOL _handshakeComplete;
    BOOL _isConnected;
    BOOL _shouldReconnect;
    NSInteger _reconnectAttempt;
    NSUInteger _connectionGen;
    NSUInteger _activeStreamGen;
    NSUInteger _pendingWriteBytes;
    NSUInteger _pendingSendCount;
    volatile BOOL _networkThreadRunning;
    NSDictionary *_activeConfig;
    NSString *_endpointURL;
    NSString *_expectedAcceptKey;
    NSString *_lastError;
}
@end

@implementation PAEdgeWebSocketClient

@synthesize delegate = _delegate;

- (id)init {
    self = [super init];
    if (self) {
        _readBuffer = [[NSMutableData alloc] init];
        _writeBuffer = [[NSMutableData alloc] init];
        _fragmentBuffer = [[NSMutableData alloc] init];
        _fragmentOpcode = 0;
        _reconnectAttempt = 0;
        _connectionGen = 0;
        _activeStreamGen = 0;
    }
    return self;
}

- (void)dealloc {
    NSThread *netThread = nil;
    @synchronized(self) {
        _shouldReconnect = NO;
        _delegate = nil;
        _connectionGen++;
        netThread = _networkThread;
    }
    if (netThread && [netThread isExecuting] && [NSThread currentThread] != netThread) {
        [self performSelector:@selector(cancelAndTeardownOnNetworkThread) onThread:netThread withObject:nil waitUntilDone:YES];
    } else {
        [self teardownStreamsOnCurrentThread];
    }
    [_readBuffer release];
    [_writeBuffer release];
    [_fragmentBuffer release];
    [_activeConfig release];
    [_endpointURL release];
    [_expectedAcceptKey release];
    [_lastError release];
    [_networkThread release];
    [super dealloc];
}

- (BOOL)isConnected {
    @synchronized(self) {
        return _isConnected;
    }
}

- (NSString *)endpointURL {
    @synchronized(self) {
        return [[_endpointURL copy] autorelease];
    }
}

- (NSString *)lastError {
    @synchronized(self) {
        return [[_lastError copy] autorelease];
    }
}

- (NSDictionary *)statusSnapshot {
    @synchronized(self) {
        return @{
            @"connected": @(_isConnected),
            @"endpoint": (_endpointURL ? [[_endpointURL copy] autorelease] : @""),
            @"last_error": (_lastError ? [[_lastError copy] autorelease] : @"")
        };
    }
}

- (NSString *)base64EncodeData:(NSData *)data {
    if (!data || [data length] == 0) return @"";
    return PABase64EncodeBytes((const uint8_t *)[data bytes], [data length]);
}

- (NSData *)base64DecodeString:(NSString *)b64String {
    return PABase64DecodeString(b64String);
}

- (NSDictionary *)parseConfigFromURLString:(NSString *)urlString token:(NSString *)token {
    NSURL *url = [NSURL URLWithString:urlString];
    if (!url || ![url host]) return nil;

    NSString *scheme = [[url scheme] lowercaseString];
    if (![scheme isEqualToString:@"wss"]) {
        // Require TLS (wss://) so bearer credentials and camera frames are never sent in cleartext
        return nil;
    }

    NSInteger port = [url port] ? [[url port] integerValue] : 443;
    NSString *path = [url path];
    if (!path || [path length] == 0) path = @"/";
    NSString *query = [url query];
    NSString *fullPath = (query && [query length] > 0) ? [NSString stringWithFormat:@"%@?%@", path, query] : path;

    NSMutableDictionary *cfg = [NSMutableDictionary dictionary];
    [cfg setObject:[url host] forKey:@"host"];
    [cfg setObject:@(port) forKey:@"port"];
    [cfg setObject:fullPath forKey:@"path"];
    [cfg setObject:urlString forKey:@"url"];
    if (token && [token length] > 0) {
        if ([token rangeOfCharacterFromSet:[NSCharacterSet controlCharacterSet]].location != NSNotFound) {
            return nil;
        }
        [cfg setObject:token forKey:@"token"];
    }
    return [[cfg copy] autorelease];
}

- (void)connectToURL:(NSString *)urlString token:(NSString *)token {
    if (!urlString || [urlString length] == 0) return;

    NSDictionary *config = [self parseConfigFromURLString:urlString token:token];

    @synchronized(self) {
        _connectionGen++;
        NSUInteger gen = _connectionGen;

        if (!config) {
            _shouldReconnect = NO;
            _isConnected = NO;
            [_lastError release];
            _lastError = [@"invalid_or_insecure_websocket_url" copy];
            if (_networkThread && _networkThreadRunning) {
                [self performSelector:@selector(cancelAndTeardownOnNetworkThread) onThread:_networkThread withObject:nil waitUntilDone:NO];
            }
            return;
        }

        _shouldReconnect = YES;
        _reconnectAttempt = 0;
        _isConnected = NO;
        [_endpointURL release];
        _endpointURL = [urlString copy];
        [_lastError release];
        _lastError = nil;
        [_activeConfig release];
        _activeConfig = [config retain];

        NSDictionary *openParams = [NSDictionary dictionaryWithObjectsAndKeys:
                                    config, @"config",
                                    @(gen), @"gen",
                                    nil];

        if (_networkThread && _networkThreadRunning) {
            [self performSelector:@selector(restartConnectionWithParams:) onThread:_networkThread withObject:openParams waitUntilDone:NO];
        } else {
            [_networkThread release];
            _networkThread = [[NSThread alloc] initWithTarget:self selector:@selector(networkThreadEntry:) object:openParams];
            _networkThreadRunning = YES;
            [_networkThread start];
        }
    }
}

- (void)disconnect {
    @synchronized(self) {
        _shouldReconnect = NO;
        _isConnected = NO;
        _connectionGen++;
        if (_networkThread && _networkThreadRunning) {
            [self performSelector:@selector(cancelAndTeardownOnNetworkThread) onThread:_networkThread withObject:nil waitUntilDone:NO];
        }
    }
}

- (void)networkThreadEntry:(NSDictionary *)initialParams {
    @autoreleasepool {
        NSRunLoop *runLoop = [NSRunLoop currentRunLoop];
        [runLoop addPort:[NSPort port] forMode:NSDefaultRunLoopMode];

        @autoreleasepool {
            [self openStreamsWithParams:initialParams];
        }

        while (YES) {
            BOOL keepRunning = NO;
            @synchronized(self) {
                keepRunning = _shouldReconnect || (_inputStream != nil) || (_outputStream != nil);
                if (!keepRunning) _networkThreadRunning = NO;
            }
            if (!keepRunning) break;
            @autoreleasepool {
                [runLoop runMode:NSDefaultRunLoopMode beforeDate:[NSDate dateWithTimeIntervalSinceNow:0.5]];
            }
        }
    }
}

- (void)cancelAndTeardownOnNetworkThread {
    [NSObject cancelPreviousPerformRequestsWithTarget:self];
    [self teardownStreamsOnCurrentThread];
}

- (void)restartConnectionWithParams:(NSDictionary *)params {
    [NSObject cancelPreviousPerformRequestsWithTarget:self];
    [self teardownStreamsOnCurrentThread];
    [self openStreamsWithParams:params];
}

- (void)teardownStreamsOnCurrentThread {
    if (_inputStream) {
        [_inputStream setDelegate:nil];
        [_inputStream removeFromRunLoop:[NSRunLoop currentRunLoop] forMode:NSDefaultRunLoopMode];
        [_inputStream close];
        [_inputStream release];
        _inputStream = nil;
    }
    if (_outputStream) {
        [_outputStream setDelegate:nil];
        [_outputStream removeFromRunLoop:[NSRunLoop currentRunLoop] forMode:NSDefaultRunLoopMode];
        [_outputStream close];
        [_outputStream release];
        _outputStream = nil;
    }
    @synchronized(self) {
        _handshakeComplete = NO;
        _isConnected = NO;
        _pendingWriteBytes = 0;
        _pendingSendCount = 0;
    }
    [_readBuffer setLength:0];
    [_writeBuffer setLength:0];
    [_fragmentBuffer setData:[NSData data]];
    _fragmentOpcode = 0;
}

- (void)openStreamsWithParams:(NSDictionary *)params {
    NSDictionary *config = [params objectForKey:@"config"];
    NSNumber *genNum = [params objectForKey:@"gen"];
    NSUInteger targetGen = genNum ? [genNum unsignedIntegerValue] : 0;

    @synchronized(self) {
        if (targetGen != _connectionGen || !_shouldReconnect || !config) {
            return;
        }
        _activeStreamGen = targetGen;
    }

    [_readBuffer setLength:0];
    [_writeBuffer setLength:0];
    [_fragmentBuffer setData:[NSData data]];
    _fragmentOpcode = 0;

    NSString *host = [config objectForKey:@"host"];
    NSInteger port = [[config objectForKey:@"port"] integerValue];
    if (!host) return;

    CFReadStreamRef readStream = NULL;
    CFWriteStreamRef writeStream = NULL;
    CFStreamCreatePairWithSocketToHost(NULL, (CFStringRef)host, (UInt32)port, &readStream, &writeStream);
    if (!readStream || !writeStream) {
        if (readStream) CFRelease(readStream);
        if (writeStream) CFRelease(writeStream);
        [self handleDisconnectWithMessage:@"stream_creation_failed" forGeneration:targetGen];
        return;
    }

    _inputStream = (NSInputStream *)readStream;
    _outputStream = (NSOutputStream *)writeStream;

    [_inputStream setProperty:NSStreamSocketSecurityLevelNegotiatedSSL forKey:NSStreamSocketSecurityLevelKey];
    [_outputStream setProperty:NSStreamSocketSecurityLevelNegotiatedSSL forKey:NSStreamSocketSecurityLevelKey];

    [_inputStream setDelegate:self];
    [_outputStream setDelegate:self];
    [_inputStream scheduleInRunLoop:[NSRunLoop currentRunLoop] forMode:NSDefaultRunLoopMode];
    [_outputStream scheduleInRunLoop:[NSRunLoop currentRunLoop] forMode:NSDefaultRunLoopMode];

    [_inputStream open];
    [_outputStream open];
    [self enqueueHandshakeWithConfig:config];

    [NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(checkHandshakeTimeoutForGenNumber:) object:@(targetGen)];
    [self performSelector:@selector(checkHandshakeTimeoutForGenNumber:) withObject:@(targetGen) afterDelay:kPAUpgradeTimeoutSeconds];
}

- (void)checkHandshakeTimeoutForGenNumber:(NSNumber *)genNum {
    NSUInteger gen = [genNum unsignedIntegerValue];
    BOOL shouldFail = NO;
    @synchronized(self) {
        if (gen == _connectionGen && gen == _activeStreamGen && !_handshakeComplete && _inputStream != nil) {
            shouldFail = YES;
        }
    }
    if (shouldFail) {
        [self handleDisconnectWithMessage:@"handshake_timeout" forGeneration:gen];
    }
}

- (void)enqueueHandshakeWithConfig:(NSDictionary *)config {
    uint8_t keyBytes[16];
    if (SecRandomCopyBytes(kSecRandomDefault, sizeof(keyBytes), keyBytes) != 0) {
        for (int i = 0; i < 16; i++) keyBytes[i] = (uint8_t)(arc4random() & 0xFF);
    }
    NSString *secKey = PABase64EncodeBytes(keyBytes, sizeof(keyBytes));

    NSString *acceptSeed = [secKey stringByAppendingString:kPAEdgeWSDefaultGUID];
    NSData *acceptData = [acceptSeed dataUsingEncoding:NSASCIIStringEncoding];
    uint8_t sha1[CC_SHA1_DIGEST_LENGTH];
    CC_SHA1([acceptData bytes], (CC_LONG)[acceptData length], sha1);
    [_expectedAcceptKey release];
    _expectedAcceptKey = [PABase64EncodeBytes(sha1, CC_SHA1_DIGEST_LENGTH) copy];

    NSString *path = [config objectForKey:@"path"];
    NSString *host = [config objectForKey:@"host"];
    NSInteger port = [[config objectForKey:@"port"] integerValue];
    NSString *token = [config objectForKey:@"token"];

    NSMutableString *req = [NSMutableString stringWithFormat:
        @"GET %@ HTTP/1.1\r\n"
        @"Host: %@:%ld\r\n"
        @"Upgrade: websocket\r\n"
        @"Connection: Upgrade\r\n"
        @"Sec-WebSocket-Key: %@\r\n"
        @"Sec-WebSocket-Version: 13\r\n"
        @"User-Agent: TARS-PhysicalAgent-iOS6/1.0\r\n",
        path, host, (long)port, secKey];

    if (token && [token length] > 0) {
        [req appendFormat:@"Authorization: Bearer %@\r\n", token];
    }
    [req appendString:@"\r\n"];

    NSData *reqData = [req dataUsingEncoding:NSUTF8StringEncoding];
    [_writeBuffer appendData:reqData];
    [self flushWriteBuffer];
}

- (void)flushWriteBuffer {
    while (_outputStream && [_outputStream hasSpaceAvailable] && [_writeBuffer length] > 0) {
        NSInteger written = [_outputStream write:(const uint8_t *)[_writeBuffer bytes] maxLength:[_writeBuffer length]];
        if (written > 0) {
            [_writeBuffer replaceBytesInRange:NSMakeRange(0, (NSUInteger)written) withBytes:NULL length:0];
        } else {
            break;
        }
    }
    @synchronized(self) {
        _pendingWriteBytes = [_writeBuffer length];
    }
}

- (BOOL)sendJSON:(NSDictionary *)jsonObject {
    if (!jsonObject || ![NSJSONSerialization isValidJSONObject:jsonObject]) return NO;

    NSUInteger targetGen = 0;
    NSThread *netThread = nil;
    @synchronized(self) {
        if (!_isConnected || !_networkThread || ![_networkThread isExecuting]) return NO;
        if (_pendingSendCount >= 64 || _pendingWriteBytes >= kPAMaxWriteBufferBytes) return NO;
        _pendingSendCount++;
        targetGen = _connectionGen;
        netThread = [[_networkThread retain] autorelease];
    }

    NSDictionary *item = [NSDictionary dictionaryWithObjectsAndKeys:
                          jsonObject, @"json",
                          @(targetGen), @"gen",
                          nil];
    [self performSelector:@selector(enqueueJSONItemOnNetworkThread:) onThread:netThread withObject:item waitUntilDone:NO];
    return YES;
}

- (void)enqueueJSONItemOnNetworkThread:(NSDictionary *)item {
    @synchronized(self) {
        if (_pendingSendCount > 0) {
            _pendingSendCount--;
        } else {
            NSLog(@"[PAEdgeWS] Warning: _pendingSendCount underflow");
        }
    }
    NSData *jsonData = nil;
    NSDictionary *jsonObject = [item objectForKey:@"json"];
    NSUInteger targetGen = [[item objectForKey:@"gen"] unsignedIntegerValue];
    if (!jsonObject) return;

    NSError *err = nil;
    jsonData = [NSJSONSerialization dataWithJSONObject:jsonObject options:0 error:&err];
    if (!jsonData || err) return;
    if ([jsonData length] > kPAMaxFramePayloadBytes) return;

    NSData *frame = [self buildFrameWithOpcode:0x1 payload:jsonData];
    if (!frame) return;

    NSDictionary *queueItem = [NSDictionary dictionaryWithObjectsAndKeys:
                               frame, @"frame",
                               @(targetGen), @"gen",
                               nil];
    [self enqueueFrameItemOnNetworkThread:queueItem];
}

- (void)enqueueFrameItemOnNetworkThread:(NSDictionary *)item {
    NSData *frame = [item objectForKey:@"frame"];
    NSUInteger targetGen = [[item objectForKey:@"gen"] unsignedIntegerValue];
    @synchronized(self) {
        // Silently drop stale frames from a superseded or closed connection generation
        if (targetGen != _connectionGen || targetGen != _activeStreamGen || !_isConnected) {
            return;
        }
        if ([_writeBuffer length] + [frame length] > kPAMaxWriteBufferBytes) {
            [self handleDisconnectWithMessage:@"write_buffer_overflow" forGeneration:targetGen];
            return;
        }
        [_writeBuffer appendData:frame];
        _pendingWriteBytes = [_writeBuffer length];
    }
    [self flushWriteBuffer];
}

- (NSData *)buildFrameWithOpcode:(uint8_t)opcode payload:(NSData *)payload {
    NSUInteger len = payload ? [payload length] : 0;
    NSMutableData *frame = [NSMutableData dataWithCapacity:len + 14];

    uint8_t header[2];
    header[0] = (uint8_t)(0x80 | (opcode & 0x0F));
    if (len < 126) {
        header[1] = (uint8_t)(0x80 | len);
        [frame appendBytes:header length:2];
    } else if (len <= 65535) {
        header[1] = (uint8_t)(0x80 | 126);
        [frame appendBytes:header length:2];
        uint8_t ext[2] = { (uint8_t)((len >> 8) & 0xFF), (uint8_t)(len & 0xFF) };
        [frame appendBytes:ext length:2];
    } else {
        header[1] = (uint8_t)(0x80 | 127);
        [frame appendBytes:header length:2];
        uint64_t len64 = (uint64_t)len;
        uint8_t ext[8];
        for (int i = 7; i >= 0; i--) {
            ext[i] = (uint8_t)(len64 & 0xFF);
            len64 >>= 8;
        }
        [frame appendBytes:ext length:8];
    }

    uint8_t mask[4];
    if (SecRandomCopyBytes(kSecRandomDefault, sizeof(mask), mask) != 0) {
        for (int i = 0; i < 4; i++) mask[i] = (uint8_t)(arc4random() & 0xFF);
    }
    [frame appendBytes:mask length:4];

    if (len > 0) {
        const uint8_t *src = (const uint8_t *)[payload bytes];
        uint8_t *masked = (uint8_t *)malloc(len);
        if (!masked) return nil;
        for (NSUInteger i = 0; i < len; i++) {
            masked[i] = src[i] ^ mask[i % 4];
        }
        [frame appendBytes:masked length:len];
        free(masked);
    }
    return frame;
}

- (void)stream:(NSStream *)aStream handleEvent:(NSStreamEvent)eventCode {
    @autoreleasepool {
        if (aStream != _inputStream && aStream != _outputStream) {
            return;
        }
        NSUInteger streamGen = 0;
        @synchronized(self) {
            streamGen = _activeStreamGen;
        }
        switch (eventCode) {
            case NSStreamEventHasSpaceAvailable:
                if (aStream == _outputStream) {
                    [self flushWriteBuffer];
                }
                break;

            case NSStreamEventHasBytesAvailable:
                if (aStream == _inputStream) {
                    uint8_t buf[4096];
                    NSInteger bytesRead = [_inputStream read:buf maxLength:sizeof(buf)];
                    if (bytesRead > 0) {
                        NSUInteger maxAllowed = _handshakeComplete ? (kPAMaxFramePayloadBytes * 2) : kPAMaxHandshakeHeaderBytes;
                        if ([_readBuffer length] + (NSUInteger)bytesRead > maxAllowed) {
                            [self handleDisconnectWithMessage:@"read_buffer_limit_exceeded" forGeneration:streamGen];
                            return;
                        }
                        [_readBuffer appendBytes:buf length:(NSUInteger)bytesRead];
                        [self processReadBufferForGeneration:streamGen];
                    } else if (bytesRead == 0) {
                        [self handleDisconnectWithMessage:@"eof" forGeneration:streamGen];
                    }
                }
                break;

            case NSStreamEventErrorOccurred: {
                NSError *err = [aStream streamError];
                [self handleDisconnectWithMessage:(err ? [err localizedDescription] : @"stream_error") forGeneration:streamGen];
                break;
            }

            case NSStreamEventEndEncountered:
                [self handleDisconnectWithMessage:@"stream_ended" forGeneration:streamGen];
                break;

            default:
                break;
        }
    }
}

- (BOOL)validateHandshakeResponse:(NSString *)headerStr {
    if (!headerStr) return NO;
    NSArray *lines = [headerStr componentsSeparatedByString:@"\r\n"];
    if ([lines count] == 0) return NO;

    NSString *statusLine = [lines objectAtIndex:0];
    if (![statusLine hasPrefix:@"HTTP/1.1 101 "]) return NO;

    NSString *acceptValue = nil;
    for (NSUInteger i = 1; i < [lines count]; i++) {
        NSString *line = [lines objectAtIndex:i];
        NSRange colon = [line rangeOfString:@":"];
        if (colon.location == NSNotFound) continue;
        NSString *name = [[[line substringToIndex:colon.location] stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]] lowercaseString];
        if ([name isEqualToString:@"sec-websocket-accept"]) {
            acceptValue = [[line substringFromIndex:colon.location + 1] stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
            break;
        }
    }

    if (!acceptValue || !_expectedAcceptKey || ![acceptValue isEqualToString:_expectedAcceptKey]) {
        return NO;
    }
    return YES;
}

- (void)processReadBufferForGeneration:(NSUInteger)streamGen {
    if (!_handshakeComplete) {
        NSData *marker = [@"\r\n\r\n" dataUsingEncoding:NSASCIIStringEncoding];
        NSRange range = [_readBuffer rangeOfData:marker options:0 range:NSMakeRange(0, [_readBuffer length])];
        if (range.location == NSNotFound) return;

        NSUInteger headerEnd = range.location + range.length;
        NSData *headerData = [_readBuffer subdataWithRange:NSMakeRange(0, headerEnd)];
        NSString *headerStr = [[[NSString alloc] initWithData:headerData encoding:NSASCIIStringEncoding] autorelease];
        [_readBuffer replaceBytesInRange:NSMakeRange(0, headerEnd) withBytes:NULL length:0];

        if (![self validateHandshakeResponse:headerStr]) {
            [self handleDisconnectWithMessage:@"handshake_rejected" forGeneration:streamGen];
            return;
        }

        [NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(checkHandshakeTimeoutForGenNumber:) object:@(streamGen)];

        @synchronized(self) {
            if (streamGen != _connectionGen) return;
            _handshakeComplete = YES;
            _isConnected = YES;
            _reconnectAttempt = 0;
        }

        NSDictionary *helloMsg = [NSDictionary dictionaryWithObject:@"hello" forKey:@"type"];
        NSData *helloData = [NSJSONSerialization dataWithJSONObject:helloMsg options:0 error:nil];
        NSData *helloFrame = [self buildFrameWithOpcode:0x1 payload:helloData];
        if (helloFrame) {
            [_writeBuffer appendData:helloFrame];
            [self flushWriteBuffer];
        }

        dispatch_async(dispatch_get_main_queue(), ^{
            id<PAEdgeWebSocketClientDelegate> del = nil;
            @synchronized(self) {
                if (streamGen == _connectionGen && _isConnected) {
                    del = _delegate;
                }
            }
            if (del && [del respondsToSelector:@selector(edgeWebSocketDidConnect:)]) {
                [del edgeWebSocketDidConnect:self];
            }
        });
    }

    while ([_readBuffer length] >= 2) {
        const uint8_t *bytes = (const uint8_t *)[_readBuffer bytes];
        NSUInteger totalLen = [_readBuffer length];
        if ((bytes[0] & 0x70) != 0) {
            [self handleDisconnectWithMessage:@"protocol_error_rsv_bits" forGeneration:streamGen];
            return;
        }
        BOOL fin = (bytes[0] & 0x80) != 0;
        uint8_t opcode = bytes[0] & 0x0F;
        if (opcode != 0x0 && opcode != 0x1 && opcode != 0x2 &&
            opcode != 0x8 && opcode != 0x9 && opcode != 0xA) {
            [self handleDisconnectWithMessage:@"protocol_error_invalid_opcode" forGeneration:streamGen];
            return;
        }
        BOOL masked = (bytes[1] & 0x80) != 0;
        if (masked) {
            [self handleDisconnectWithMessage:@"protocol_error_masked_server_frame" forGeneration:streamGen];
            return;
        }
        uint64_t payloadLen = bytes[1] & 0x7F;
        BOOL isControl = (opcode == 0x8 || opcode == 0x9 || opcode == 0xA);
        if (isControl && (!fin || payloadLen > 125)) {
            [self handleDisconnectWithMessage:@"protocol_error_control_frame" forGeneration:streamGen];
            return;
        }
        NSUInteger offset = 2;

        if (payloadLen == 126) {
            if (totalLen < offset + 2) return;
            payloadLen = ((uint64_t)bytes[offset] << 8) | (uint64_t)bytes[offset + 1];
            if (payloadLen < 126) {
                [self handleDisconnectWithMessage:@"protocol_error_non_minimal_length" forGeneration:streamGen];
                return;
            }
            offset += 2;
        } else if (payloadLen == 127) {
            if (totalLen < offset + 8) return;
            if ((bytes[offset] & 0x80) != 0) {
                [self handleDisconnectWithMessage:@"protocol_error_non_minimal_length" forGeneration:streamGen];
                return;
            }
            payloadLen = 0;
            for (int i = 0; i < 8; i++) {
                payloadLen = (payloadLen << 8) | (uint64_t)bytes[offset + i];
            }
            if (payloadLen < 65536) {
                [self handleDisconnectWithMessage:@"protocol_error_non_minimal_length" forGeneration:streamGen];
                return;
            }
            offset += 8;
        }

        if (payloadLen > kPAMaxFramePayloadBytes) {
            [self handleDisconnectWithMessage:@"frame_too_large" forGeneration:streamGen];
            return;
        }
        if (totalLen < offset + (NSUInteger)payloadLen) return;

        NSData *payload = [NSData dataWithBytes:(bytes + offset) length:(NSUInteger)payloadLen];
        [_readBuffer replaceBytesInRange:NSMakeRange(0, offset + (NSUInteger)payloadLen) withBytes:NULL length:0];

        if (opcode == 0x8) {
            if ([payload length] == 1) {
                [self handleDisconnectWithMessage:@"protocol_error_invalid_close_frame" forGeneration:streamGen];
                return;
            }
            if ([payload length] >= 2) {
                const uint8_t *cp = (const uint8_t *)[payload bytes];
                uint16_t closeCode = ((uint16_t)cp[0] << 8) | (uint16_t)cp[1];
                BOOL invalidCloseCode = (closeCode < 1000) ||
                                        (closeCode == 1004) ||
                                        (closeCode == 1005) ||
                                        (closeCode == 1006) ||
                                        (closeCode == 1015) ||
                                        (closeCode >= 5000);
                if (invalidCloseCode) {
                    [self handleDisconnectWithMessage:@"protocol_error_invalid_close_code" forGeneration:streamGen];
                    return;
                }
            }
            if ([payload length] > 2) {
                NSData *reasonData = [payload subdataWithRange:NSMakeRange(2, [payload length] - 2)];
                NSString *reasonStr = [[NSString alloc] initWithData:reasonData encoding:NSUTF8StringEncoding];
                BOOL validReason = (reasonStr != nil);
                [reasonStr release];
                if (!validReason) {
                    [self handleDisconnectWithMessage:@"protocol_error_invalid_utf8" forGeneration:streamGen];
                    return;
                }
            }
            [self handleDisconnectWithMessage:@"server_closed" forGeneration:streamGen];
            return;
        } else if (opcode == 0x9) {
            NSData *pong = [self buildFrameWithOpcode:0xA payload:payload];
            if (pong) {
                if ([_writeBuffer length] + [pong length] > kPAMaxWriteBufferBytes) {
                    [self handleDisconnectWithMessage:@"write_buffer_limit_exceeded" forGeneration:streamGen];
                    return;
                }
                [_writeBuffer appendData:pong];
                [self flushWriteBuffer];
            }
        } else if (opcode == 0xA) {
            continue;
        } else if (opcode == 0x1 || opcode == 0x2 || opcode == 0x0) {
            NSData *completePayload = nil;
            uint8_t messageOpcode = opcode;
            if (opcode == 0x1 || opcode == 0x2) {
                if (_fragmentOpcode != 0) {
                    [self handleDisconnectWithMessage:@"protocol_error_interleaved_frame" forGeneration:streamGen];
                    return;
                }
                if (fin) {
                    [_fragmentBuffer setLength:0];
                    _fragmentOpcode = 0;
                    completePayload = payload;
                } else {
                    [_fragmentBuffer setLength:0];
                    [_fragmentBuffer appendData:payload];
                    _fragmentOpcode = opcode;
                }
            } else {
                // opcode == 0x0 continuation frame per RFC 6455 section 5.4
                if (_fragmentOpcode != 0x1 && _fragmentOpcode != 0x2) {
                    [self handleDisconnectWithMessage:@"protocol_error_unexpected_continuation" forGeneration:streamGen];
                    return;
                }
                if ([_fragmentBuffer length] + [payload length] > kPAMaxFramePayloadBytes) {
                    [self handleDisconnectWithMessage:@"fragmented_message_too_large" forGeneration:streamGen];
                    return;
                }
                [_fragmentBuffer appendData:payload];
                if (fin) {
                    messageOpcode = _fragmentOpcode;
                    completePayload = [[_fragmentBuffer copy] autorelease];
                    [_fragmentBuffer setLength:0];
                    _fragmentOpcode = 0;
                }
            }

            if (completePayload && messageOpcode == 0x1) {
                NSString *utf8Check = [[NSString alloc] initWithData:completePayload encoding:NSUTF8StringEncoding];
                BOOL validUTF8 = (utf8Check != nil);
                [utf8Check release];
                if (!validUTF8) {
                    [self handleDisconnectWithMessage:@"protocol_error_invalid_utf8" forGeneration:streamGen];
                    return;
                }
                NSError *jsonErr = nil;
                id obj = [NSJSONSerialization JSONObjectWithData:completePayload options:0 error:&jsonErr];
                if (!jsonErr && [obj isKindOfClass:[NSDictionary class]]) {
                    NSDictionary *dictCopy = [[(NSDictionary *)obj retain] autorelease];
                    dispatch_async(dispatch_get_main_queue(), ^{
                        id<PAEdgeWebSocketClientDelegate> del = nil;
                        @synchronized(self) {
                            if (streamGen == _connectionGen && _isConnected) {
                                del = _delegate;
                            }
                        }
                        if (del && [del respondsToSelector:@selector(edgeWebSocket:didReceiveJSON:)]) {
                            [del edgeWebSocket:self didReceiveJSON:dictCopy];
                        }
                    });
                }
            }
        }
    }
}

- (void)handleDisconnectWithMessage:(NSString *)message forGeneration:(NSUInteger)streamGen {
    NSDictionary *retryParams = nil;
    NSTimeInterval delay = 0.0;

    @synchronized(self) {
        if (streamGen != _connectionGen) {
            return;
        }
        [_lastError release];
        _lastError = [message copy];
        if (_shouldReconnect && _activeConfig) {
            delay = MIN(30.0, pow(2.0, (double)MIN(_reconnectAttempt, 4)));
            _reconnectAttempt++;
            retryParams = [NSDictionary dictionaryWithObjectsAndKeys:
                           _activeConfig, @"config",
                           @(streamGen), @"gen",
                           nil];
        }
    }

    [self teardownStreamsOnCurrentThread];

    NSError *err = [NSError errorWithDomain:@"PAEdgeWebSocket"
                                       code:-1
                                   userInfo:[NSDictionary dictionaryWithObject:(message ? message : @"disconnected") forKey:NSLocalizedDescriptionKey]];
    dispatch_async(dispatch_get_main_queue(), ^{
        id<PAEdgeWebSocketClientDelegate> del = nil;
        @synchronized(self) {
            if (streamGen == _connectionGen) {
                del = _delegate;
            }
        }
        if (del && [del respondsToSelector:@selector(edgeWebSocket:didDisconnectWithError:)]) {
            [del edgeWebSocket:self didDisconnectWithError:err];
        }
    });

    if (retryParams) {
        [self performSelector:@selector(openStreamsWithParams:) withObject:retryParams afterDelay:delay];
    }
}

@end
