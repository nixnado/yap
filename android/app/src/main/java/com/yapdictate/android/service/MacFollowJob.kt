package com.yapdictate.android.service

import android.app.job.JobInfo
import android.app.job.JobParameters
import android.app.job.JobScheduler
import android.app.job.JobService
import android.content.ComponentName
import android.content.Context
import com.yapdictate.android.core.isLocalNetworkHost
import com.yapdictate.android.yap
import kotlinx.coroutines.Job
import kotlinx.coroutines.launch

/**
 * Fetches what the Mac has heard now and then while Yap isn't open. Android decides when exactly, and
 * lets it wait while the phone is asleep. It's gone after a restart, until Yap or its keyboard runs again.
 */
class MacFollowJob : JobService() {
    private var work: Job? = null

    override fun onStartJob(params: JobParameters): Boolean {
        work = yap.scope.launch {
            // Whatever comes of it: a Mac that's away is asked again next time.
            yap.follower.look(APART_MS)
            jobFinished(params, false)
        }
        return true
    }

    override fun onStopJob(params: JobParameters): Boolean {
        work?.cancel()
        return false
    }

    companion object {
        private const val ID = 4101
        private const val EVERY_MS = 15 * 60_000L
        private const val APART_MS = 5 * 60_000L

        /** On for the Mac at [host], or off if that's null. */
        fun set(context: Context, host: String?) {
            val jobs = context.getSystemService(JobScheduler::class.java) ?: return
            if (host == null) return jobs.cancel(ID)
            // At home it's on your Wi-Fi. Only one with an address of its own is reached from elsewhere.
            val network = if (isLocalNetworkHost(host)) JobInfo.NETWORK_TYPE_UNMETERED else JobInfo.NETWORK_TYPE_ANY
            // The same one again would start its quarter of an hour over, and never come to an end of it.
            if (jobs.getPendingJob(ID)?.let { it.networkType == network && it.intervalMillis == EVERY_MS } == true) return
            jobs.schedule(
                JobInfo.Builder(ID, ComponentName(context, MacFollowJob::class.java)).setPeriodic(EVERY_MS, EVERY_MS / 3)
                    .setRequiredNetworkType(network).setRequiresBatteryNotLow(true).build()
            )
        }
    }
}
