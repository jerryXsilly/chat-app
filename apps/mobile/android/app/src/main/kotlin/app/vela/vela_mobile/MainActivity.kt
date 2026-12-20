package app.vela.vela_mobile

import android.content.ActivityNotFoundException
import android.content.Intent
import android.net.Uri
import android.os.Bundle
import androidx.activity.result.contract.ActivityResultContracts
import io.flutter.embedding.android.FlutterFragmentActivity

/**
 * Hosts the shared Flutter engine from [VelaPlatform]. The engine outlives
 * this activity, so closing the screen does not stop Vela's realtime
 * connection while the background service is running.
 */
class MainActivity : FlutterFragmentActivity() {
    private var pickCallback: ((Uri?) -> Unit)? = null
    private var saveCallback: ((Uri?) -> Unit)? = null

    private val pickLauncher = registerForActivityResult(ActivityResultContracts.StartActivityForResult()) { result ->
        val callback = pickCallback
        pickCallback = null
        callback?.invoke(if (result.resultCode == RESULT_OK) result.data?.data else null)
    }

    private val saveLauncher = registerForActivityResult(ActivityResultContracts.StartActivityForResult()) { result ->
        val callback = saveCallback
        saveCallback = null
        callback?.invoke(if (result.resultCode == RESULT_OK) result.data?.data else null)
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        // The engine must exist before the Flutter fragment looks it up.
        VelaPlatform.engine(this)
        VelaPlatform.attach(this)
        super.onCreate(savedInstanceState)
        VelaPlatform.takeRoute(intent)
    }

    override fun getCachedEngineId(): String = VelaPlatform.ENGINE_ID

    override fun shouldDestroyEngineWithHost(): Boolean = false

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        VelaPlatform.takeRoute(intent)
    }

    override fun onStart() {
        super.onStart()
        VelaPlatform.attach(this)
        VelaPlatform.visible = true
    }

    override fun onStop() {
        VelaPlatform.visible = false
        super.onStop()
    }

    override fun onDestroy() {
        VelaPlatform.detach(this)
        pickCallback?.invoke(null)
        pickCallback = null
        saveCallback?.invoke(null)
        saveCallback = null
        super.onDestroy()
    }

    /** System document picker. Returns false when another dialog is open. */
    fun pickDocument(callback: (Uri?) -> Unit): Boolean {
        if (pickCallback != null) return false
        pickCallback = callback
        val intent = Intent(Intent.ACTION_OPEN_DOCUMENT)
            .addCategory(Intent.CATEGORY_OPENABLE)
            .setType("*/*")
        return try {
            pickLauncher.launch(intent)
            true
        } catch (e: ActivityNotFoundException) {
            pickCallback = null
            callback(null)
            true
        }
    }

    /** System "save as" dialog. Returns false when another dialog is open. */
    fun createDocument(name: String, mimeType: String, callback: (Uri?) -> Unit): Boolean {
        if (saveCallback != null) return false
        saveCallback = callback
        val intent = Intent(Intent.ACTION_CREATE_DOCUMENT)
            .addCategory(Intent.CATEGORY_OPENABLE)
            .setType(mimeType)
            .putExtra(Intent.EXTRA_TITLE, name)
        return try {
            saveLauncher.launch(intent)
            true
        } catch (e: ActivityNotFoundException) {
            saveCallback = null
            callback(null)
            true
        }
    }
}
