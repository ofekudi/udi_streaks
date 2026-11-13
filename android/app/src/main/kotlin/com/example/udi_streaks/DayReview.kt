package com.example.udi_streaks

import android.app.AlarmManager
import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.os.Build
import android.provider.Settings
import java.text.SimpleDateFormat
import java.util.Calendar
import java.util.Date
import java.util.Locale

/** The nightly habit review: one alarm a day that opens [ReviewActivity] over whatever is on screen. */
object DayReview {
    const val HOUR = 21
    const val MINUTE = 30

    const val ACTION_SHOW = "com.example.udi_streaks.SHOW_DAY_REVIEW"

    /** Arms the alarm for the next [HOUR]:[MINUTE], replacing any armed one. */
    fun schedule(context: Context) {
        val at = Calendar.getInstance().apply {
            set(Calendar.HOUR_OF_DAY, HOUR)
            set(Calendar.MINUTE, MINUTE)
            set(Calendar.SECOND, 0)
            set(Calendar.MILLISECOND, 0)
            if (timeInMillis <= System.currentTimeMillis()) add(Calendar.DAY_OF_YEAR, 1)
        }.timeInMillis
        val pending = PendingIntent.getBroadcast(
            context,
            0,
            Intent(context, DayReviewReceiver::class.java).setAction(ACTION_SHOW),
            PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT,
        )
        val alarms = context.getSystemService(AlarmManager::class.java)
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.S || alarms.canScheduleExactAlarms()) {
            alarms.setExactAndAllowWhileIdle(AlarmManager.RTC_WAKEUP, at, pending)
        } else {
            alarms.setAndAllowWhileIdle(AlarmManager.RTC_WAKEUP, at, pending)
        }
    }

    /**
     * Opens the popup for today. Android blocks activity starts from the background unless the
     * app may "Display over other apps"; without that grant there is nothing to show.
     */
    fun show(context: Context) {
        if (!Settings.canDrawOverlays(context)) return
        val day = SimpleDateFormat("yyyy-MM-dd", Locale.US).format(Date())
        context.startActivity(
            Intent(context, ReviewActivity::class.java)
                // FlutterActivity hands this extra to Dart as the initial route.
                .putExtra("route", "/review/$day")
                .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TASK),
        )
    }
}

/**
 * Fires the review and re-arms it. An alarm is one-shot, and a reboot, an app update or a clock
 * change drops or skews the armed one, so every broadcast here re-arms.
 */
class DayReviewReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        DayReview.schedule(context)
        if (intent.action == DayReview.ACTION_SHOW) DayReview.show(context)
    }
}
