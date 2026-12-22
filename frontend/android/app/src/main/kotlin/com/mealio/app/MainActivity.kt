package com.mealio.app

import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine

class MainActivity : FlutterActivity() {
    private var google: GoogleCredentialChannel? = null
    private var milo: MiloChannel? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        google = GoogleCredentialChannel(this, flutterEngine.dartExecutor.binaryMessenger)
        milo = MiloChannel(flutterEngine, assets)
    }

    override fun onResume() {
        super.onResume()
        milo?.setResumed(true)
    }

    override fun onPause() {
        milo?.setResumed(false)
        super.onPause()
    }

    override fun cleanUpFlutterEngine(flutterEngine: FlutterEngine) {
        google?.close()
        google = null
        milo?.close()
        milo = null
        super.cleanUpFlutterEngine(flutterEngine)
    }
}
