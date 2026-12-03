#import <UIKit/UIKit.h>

NSMutableArray<NSDictionary *> *localVersionList, *remoteVersionList;

@interface LauncherNavigationController : UINavigationController

@property(nonatomic) UIProgressView *progressViewMain, *progressViewSub;
@property(nonatomic) UILabel* progressText;

- (void)fetchLocalVersionList;
- (void)updateHostedDownloadProgress:(uint64_t)done total:(uint64_t)total files:(uint64_t)files filesTotal:(uint64_t)filesTotal downloadedBytes:(uint64_t)downloadedBytes;
- (void)updateHostedDownloadStatus:(NSString *)title detail:(NSString *)detail;
- (void)finishHostedDownloadProgress;
- (void)refreshPlayEnabled;

@end
