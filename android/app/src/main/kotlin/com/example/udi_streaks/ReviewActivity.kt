package com.example.udi_streaks

import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.android.FlutterActivityLaunchConfigs.BackgroundMode

/** The nightly review popup: its own Flutter engine running `reviewMain` in a transparent window. */
class ReviewActivity : FlutterActivity() {
    override fun getDartEntrypointFunctionName(): String = "reviewMain"

    override fun getBackgroundMode(): BackgroundMode = BackgroundMode.transparent
}
