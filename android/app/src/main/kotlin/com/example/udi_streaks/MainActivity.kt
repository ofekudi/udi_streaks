package com.example.udi_streaks

import android.os.Bundle
import io.flutter.embedding.android.FlutterActivity

class MainActivity : FlutterActivity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        // Arms the nightly review on first launch after install.
        DayReview.schedule(this)
    }
}
