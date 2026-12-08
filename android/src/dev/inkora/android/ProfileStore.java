package dev.inkora.android;

import android.content.Context;
import java.io.IOException;

/** Android supplies only its private root and packaged assets to portable setup. */
final class ProfileStore extends BootstrapProfile {
    ProfileStore(Context context) throws IOException {
        super(context.getNoBackupFilesDir(), context.getAssets()::open);
    }
}
