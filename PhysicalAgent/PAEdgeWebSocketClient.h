#import <Foundation/Foundation.h>

@class PAEdgeWebSocketClient;

@protocol PAEdgeWebSocketClientDelegate <NSObject>
@optional
- (void)edgeWebSocketDidConnect:(PAEdgeWebSocketClient *)client;
- (void)edgeWebSocket:(PAEdgeWebSocketClient *)client didReceiveJSON:(NSDictionary *)json;
- (void)edgeWebSocket:(PAEdgeWebSocketClient *)client didDisconnectWithError:(NSError *)error;
@end

@interface PAEdgeWebSocketClient : NSObject <NSStreamDelegate>

@property (nonatomic, assign) id<PAEdgeWebSocketClientDelegate> delegate;
@property (nonatomic, readonly) BOOL isConnected;
@property (nonatomic, readonly, copy) NSString *endpointURL;
@property (nonatomic, readonly, copy) NSString *lastError;

- (void)connectToURL:(NSString *)urlString token:(NSString *)token;
- (void)disconnect;
- (BOOL)sendJSON:(NSDictionary *)jsonObject;
- (NSDictionary *)statusSnapshot;
- (NSString *)base64EncodeData:(NSData *)data;
- (NSData *)base64DecodeString:(NSString *)b64String;

@end
