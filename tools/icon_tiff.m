// Maintainer-only TIFF export: preserve the logical size of both Retina reps.
#import <Cocoa/Cocoa.h>

int main(int argc, const char *argv[]) {
    @autoreleasepool {
        if (argc != 4) return 1;
        NSMutableArray<NSImageRep *> *representations = [NSMutableArray array];
        for (int index = 1; index <= 2; ++index) {
            NSImageRep *rep = [NSBitmapImageRep imageRepWithContentsOfFile:@(argv[index])];
            if (!rep || rep.pixelsWide != 18 * index || rep.pixelsHigh != 18 * index) return 2;
            rep.size = NSMakeSize(18, 18);
            [representations addObject:rep];
        }
        NSData *data = [NSBitmapImageRep representationOfImageRepsInArray:representations
            usingType:NSBitmapImageFileTypeTIFF
            properties:@{NSImageCompressionMethod: @(NSTIFFCompressionLZW)}];
        return [data writeToFile:@(argv[3]) atomically:YES] ? 0 : 3;
    }
}
