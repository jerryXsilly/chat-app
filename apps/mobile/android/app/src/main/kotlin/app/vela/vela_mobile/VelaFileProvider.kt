package app.vela.vela_mobile

import androidx.core.content.FileProvider

/**
 * Grants other apps temporary read access to decrypted chat files that the
 * user chose to open ("Open with…"). Own subclass so it never clashes with
 * providers declared by plugins.
 */
class VelaFileProvider : FileProvider()
