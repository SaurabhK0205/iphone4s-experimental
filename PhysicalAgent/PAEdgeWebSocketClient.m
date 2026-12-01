#import "PAEdgeWebSocketClient.h"
#import <CommonCrypto/CommonDigest.h>
#import <Security/Security.h>

static NSString *const kPAEdgeWSDefaultGUID = @"258EAFA5-E914-47DA-95CA-C5AB0DC85B11";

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

@interface PAEdgeWebSocketClient () {
    NSInputStream *_inputStream;
    NSOutputStream *_outputStream;
    NSThread *_networkThread;
    NSMutableData *_readBuffer;
    NSMutableData *_writeBuffer;
    BOOL _handshakeComplete;
    BOOL _isConnected;
    BOOL _shouldReconnect;
    NSInteger _reconnectAttempt;
    NSString *_endpointURL;
    NSString *_authToken;
    NSString *_expectedAcceptKey;
    NSString *_lastError;
    NSString *_parsedHost;
    NSInteger _parsedPort;
    NSString *_parsedPath;
    BOOL _useTLS;
}
@end

@implementation PAEdgeWebSocketClient

@synthesize delegate = _delegate;
@synthesize isConnected = _isConnected;
@synthesize endpointURL = _endpointURL;
@synthesize lastError = _lastError;

- (id)init {
    self = [super init];
    if (self) {
        _readBuffer = [[NSMutableData alloc] init];
        _writeBuffer = [[NSMutableData alloc] init];
        _reconnectAttempt = 0;
    }
    return self;
}

- (void)dealloc {
    _shouldReconnect = NO;
    [self teardownStreamsOnCurrentThread];
    [_readBuffer release];
    [_writeBuffer release];
    [_endpointURL release];
    [_authToken release];
    [_expectedAcceptKey release];
    [_lastError release];
    [_parsedHost release];
    [_parsedPath release];
    [_networkThread release];
    [super dealloc];
}

- (NSString *)base64EncodeData:(NSData *)data {
    if (!data || [data length] == 0) return @"";
    return PABase64EncodeBytes((const uint8_t *)[data bytes], [data length]);
}

- (BOOL)parseURLString:(NSString *)urlString {
    NSURL *url = [NSURL URLWithString:urlString];
    if (!url || ![url host]) return NO;

    NSString *scheme = [[url scheme] lowercaseString];
    if ([scheme isEqualToString:@"wss"]) {
        _useTLS = YES;
        _parsedPort = [url port] ? [[url port] integerValue] : 443;
    } else if ([scheme isEqualToString:@"ws"]) {
        _useTLS = NO;
        _parsedPort = [url port] ? [[url port] integerValue] : 80;
    } else {
        return NO;
    }

    [_parsedHost release];
    _parsedHost = [[url host] copy];

    NSString *path = [url path];
    if (!path || [path length] == 0) path = @"/";
    NSString *query = [url query];
    NSString *fullPath = (query && [query length] > 0) ? [NSString stringWithFormat:@"%@?%@", path, query] : path;
    [_parsedPath release];
    _parsedPath = [fullPath copy];
    return YES;
}

- (void)connectToURL:(NSString *)urlString token:(NSString *)token {
    if (!urlString || [urlString length] == 0) return;

    @synchronized(self) {
        _shouldReconnect = YES;
        _reconnectAttempt = 0;
        [_endpointURL release];
        _endpointURL = [urlString copy];
        [_authToken release];
        _authToken = [token copy];
        [_lastError release];
        _lastError = nil;

        if (![self parseURLString:urlString]) {
            _lastError = [@"invalid_websocket_url" copy];
            return;
        }

        if (_networkThread && [_networkThread isExecuting]) {
            [self performSelector:@selector(restartConnectionOnNetworkThread) onThread:_networkThread withObject:nil waitUntilDone:NO];
        } else {
            [_networkThread release];
            _networkThread = [[NSThread alloc] initWithTarget:self selector:@selector(networkThreadEntry) object:nil];
            [_networkThread start];
        }
    }
}

- (void)disconnect {
    @synchronized(self) {
        _shouldReconnect = NO;
        _isConnected = NO;
        if (_networkThread && [_networkThread isExecuting]) {
            [self performSelector:@selector(teardownStreamsOnCurrentThread) onThread:_networkThread withObject:nil waitUntilDone:NO];
        }
    }
}

- (void)networkThreadEntry {
    NSAutoreleasePool *pool = [[NSAutoreleasePool alloc] init];
    NSRunLoop *runLoop = [NSRunLoop currentRunLoop];
    [runLoop addPort:[NSPort port] forMode:NSDefaultRunLoopMode];

    [self openStreamsOnCurrentThread];

    while (_shouldReconnect || _inputStream != nil || _outputStream != nil) {
        NSAutoreleasePool *loopPool = [[NSAutoreleasePool alloc] init];
        [runLoop runMode:NSDefaultRunLoopMode beforeDate:[NSDate dateWithTimeIntervalSinceNow:0.5]];
        [loopPool drain];
    }

    [pool drain];
}

- (void)restartConnectionOnNetworkThread {
    [self teardownStreamsOnCurrentThread];
    [self openStreamsOnCurrentThread];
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
    _handshakeComplete = NO;
    _isConnected = NO;
    [_readBuffer setLength:0];
    [_writeBuffer setLength:0];
}

- (void)openStreamsOnCurrentThread {
    if (!_parsedHost) return;

    CFReadStreamRef readStream = NULL;
    CFWriteStreamRef writeStream = NULL;
    CFStreamCreatePairWithSocketToHost(NULL, (CFStringRef)_parsedHost, (UInt32)_parsedPort, &readStream, &writeStream);
    if (!readStream || !writeStream) {
        if (readStream) CFRelease(readStream);
        if (writeStream) CFRelease(writeStream);
        [self handleDisconnectWithMessage:@"stream_creation_failed"];
        return;
    }

    _inputStream = (NSInputStream *)readStream;
    _outputStream = (NSOutputStream *)writeStream;

    if (_useTLS) {
        [_inputStream setProperty:NSStreamSocketSecurityLevelNegotiatedSSL forKey:NSStreamSocketSecurityLevelKey];
        [_outputStream setProperty:NSStreamSocketSecurityLevelNegotiatedSSL forKey:NSStreamSocketSecurityLevelKey];
    }

    [_inputStream setDelegate:self];
    [_outputStream setDelegate:self];
    [_inputStream scheduleInRunLoop:[NSRunLoop currentRunLoop] forMode:NSDefaultRunLoopMode];
    [_outputStream scheduleInRunLoop:[NSRunLoop currentRunLoop] forMode:NSDefaultRunLoopMode];

    [_inputStream open];
    [_outputStream open];
    [self enqueueHandshake];
}

- (void)enqueueHandshake {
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

    NSMutableString *req = [NSMutableString stringWithFormat:
        @"GET %@ HTTP/1.1\r\n"
        @"Host: %@:%ld\r\n"
        @"Upgrade: websocket\r\n"
        @"Connection: Upgrade\r\n"
        @"Sec-WebSocket-Key: %@\r\n"
        @"Sec-WebSocket-Version: 13\r\n"
        @"User-Agent: TARS-PhysicalAgent-iOS6/1.0\r\n",
        _parsedPath, _parsedHost, (long)_parsedPort, secKey];

    if (_authToken && [_authToken length] > 0) {
        [req appendFormat:@"Authorization: Bearer %@\r\n", _authToken];
    }
    [req appendString:@"\r\n"];

    NSData *reqData = [req dataUsingEncoding:NSUTF8StringEncoding];
    [_writeBuffer appendData:reqData];
    [self flushWriteBuffer];
}

- (void)flushWriteBuffer {
    if (!_outputStream || ![_outputStream hasSpaceAvailable] || [_writeBuffer length] == 0) return;
    NSInteger written = [_outputStream write:(const uint8_t *)[_writeBuffer bytes] maxLength:[_writeBuffer length]];
    if (written > 0) {
        [_writeBuffer replaceBytesInRange:NSMakeRange(0, (NSUInteger)written) withBytes:NULL length:0];
    }
}

- (BOOL)sendJSON:(NSDictionary *)jsonObject {
    if (!jsonObject || !_isConnected) return NO;
    NSError *err = nil;
    NSData *jsonData = [NSJSONSerialization dataWithJSONObject:jsonObject options:0 error:&err];
    if (!jsonData || err) return NO;

    NSData *frame = [self buildFrameWithOpcode:0x1 payload:jsonData];
    if (!frame) return NO;

    if (_networkThread && [_networkThread isExecuting]) {
        [self performSelector:@selector(enqueueFrameOnNetworkThread:) onThread:_networkThread withObject:frame waitUntilDone:NO];
        return YES;
    }
    return NO;
}

- (void)enqueueFrameOnNetworkThread:(NSData *)frame {
    [_writeBuffer appendData:frame];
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
                    [_readBuffer appendBytes:buf length:(NSUInteger)bytesRead];
                    [self processReadBuffer];
                } else if (bytesRead == 0) {
                    [self handleDisconnectWithMessage:@"eof"];
                }
            }
            break;

        case NSStreamEventErrorOccurred: {
            NSError *err = [aStream streamError];
            [self handleDisconnectWithMessage:(err ? [err localizedDescription] : @"stream_error")];
            break;
        }

        case NSStreamEventEndEncountered:
            [self handleDisconnectWithMessage:@"stream_ended"];
            break;

        default:
            break;
    }
}

- (void)processReadBuffer {
    if (!_handshakeComplete) {
        NSData *marker = [@"\r\n\r\n" dataUsingEncoding:NSASCIIStringEncoding];
        NSRange range = [_readBuffer rangeOfData:marker options:0 range:NSMakeRange(0, [_readBuffer length])];
        if (range.location == NSNotFound) return;

        NSUInteger headerEnd = range.location + range.length;
        NSData *headerData = [_readBuffer subdataWithRange:NSMakeRange(0, headerEnd)];
        NSString *headerStr = [[[NSString alloc] initWithData:headerData encoding:NSASCIIStringEncoding] autorelease];
        [_readBuffer replaceBytesInRange:NSMakeRange(0, headerEnd) withBytes:NULL length:0];

        if (!headerStr || [headerStr rangeOfString:@" 101 "].location == NSNotFound) {
            [self handleDisconnectWithMessage:@"handshake_rejected"];
            return;
        }

        _handshakeComplete = YES;
        _isConnected = YES;
        _reconnectAttempt = 0;

        NSDictionary *helloMsg = [NSDictionary dictionaryWithObject:@"hello" forKey:@"type"];
        NSData *helloData = [NSJSONSerialization dataWithJSONObject:helloMsg options:0 error:nil];
        NSData *helloFrame = [self buildFrameWithOpcode:0x1 payload:helloData];
        if (helloFrame) {
            [_writeBuffer appendData:helloFrame];
            [self flushWriteBuffer];
        }

        id<PAEdgeWebSocketClientDelegate> del = _delegate;
        if (del && [del respondsToSelector:@selector(edgeWebSocketDidConnect:)]) {
            dispatch_async(dispatch_get_main_queue(), ^{
                [del edgeWebSocketDidConnect:self];
            });
        }
    }

    while ([_readBuffer length] >= 2) {
        const uint8_t *bytes = (const uint8_t *)[_readBuffer bytes];
        NSUInteger totalLen = [_readBuffer length];
        uint8_t opcode = bytes[0] & 0x0F;
        BOOL masked = (bytes[1] & 0x80) != 0;
        uint64_t payloadLen = bytes[1] & 0x7F;
        NSUInteger offset = 2;

        if (payloadLen == 126) {
            if (totalLen < offset + 2) return;
            payloadLen = ((uint64_t)bytes[offset] << 8) | (uint64_t)bytes[offset + 1];
            offset += 2;
        } else if (payloadLen == 127) {
            if (totalLen < offset + 8) return;
            payloadLen = 0;
            for (int i = 0; i < 8; i++) {
                payloadLen = (payloadLen << 8) | (uint64_t)bytes[offset + i];
            }
            offset += 8;
        }

        uint8_t maskKey[4] = {0, 0, 0, 0};
        if (masked) {
            if (totalLen < offset + 4) return;
            memcpy(maskKey, bytes + offset, 4);
            offset += 4;
        }

        if (payloadLen > 32 * 1024 * 1024) {
            [self handleDisconnectWithMessage:@"frame_too_large"];
            return;
        }
        if (totalLen < offset + (NSUInteger)payloadLen) return;

        NSMutableData *payload = [NSMutableData dataWithBytes:(bytes + offset) length:(NSUInteger)payloadLen];
        if (masked && payloadLen > 0) {
            uint8_t *pBytes = (uint8_t *)[payload mutableBytes];
            for (NSUInteger i = 0; i < (NSUInteger)payloadLen; i++) {
                pBytes[i] ^= maskKey[i % 4];
            }
        }

        [_readBuffer replaceBytesInRange:NSMakeRange(0, offset + (NSUInteger)payloadLen) withBytes:NULL length:0];

        if (opcode == 0x8) {
            [self handleDisconnectWithMessage:@"server_closed"];
            return;
        } else if (opcode == 0x9) {
            NSData *pong = [self buildFrameWithOpcode:0xA payload:payload];
            if (pong) {
                [_writeBuffer appendData:pong];
                [self flushWriteBuffer];
            }
        } else if (opcode == 0x1) {
            NSError *jsonErr = nil;
            id obj = [NSJSONSerialization JSONObjectWithData:payload options:0 error:&jsonErr];
            if (!jsonErr && [obj isKindOfClass:[NSDictionary class]]) {
                id<PAEdgeWebSocketClientDelegate> del = _delegate;
                if (del && [del respondsToSelector:@selector(edgeWebSocket:didReceiveJSON:)]) {
                    NSDictionary *dictCopy = [[(NSDictionary *)obj retain] autorelease];
                    dispatch_async(dispatch_get_main_queue(), ^{
                        [del edgeWebSocket:self didReceiveJSON:dictCopy];
                    });
                }
            }
        }
    }
}

- (void)handleDisconnectWithMessage:(NSString *)message {
    [_lastError release];
    _lastError = [message copy];
    [self teardownStreamsOnCurrentThread];

    NSError *err = [NSError errorWithDomain:@"PAEdgeWebSocket"
                                       code:-1
                                   userInfo:[NSDictionary dictionaryWithObject:(message ? message : @"disconnected") forKey:NSLocalizedDescriptionKey]];
    id<PAEdgeWebSocketClientDelegate> del = _delegate;
    if (del && [del respondsToSelector:@selector(edgeWebSocket:didDisconnectWithError:)]) {
        dispatch_async(dispatch_get_main_queue(), ^{
            [del edgeWebSocket:self didDisconnectWithError:err];
        });
    }

    if (_shouldReconnect) {
        NSTimeInterval delay = MIN(30.0, pow(2.0, (double)MIN(_reconnectAttempt, 4)));
        _reconnectAttempt++;
        [self performSelector:@selector(openStreamsOnCurrentThread) withObject:nil afterDelay:delay];
    }
}

@end
