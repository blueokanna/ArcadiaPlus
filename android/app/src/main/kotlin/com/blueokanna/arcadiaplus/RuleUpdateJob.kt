package com.blueokanna.arcadiaplus

import android.app.job.JobInfo
import android.app.job.JobParameters
import android.app.job.JobScheduler
import android.app.job.JobService
import android.content.ComponentName
import android.content.Context
import java.util.concurrent.TimeUnit

class RuleUpdateJob : JobService() {
    companion object {
        private const val ID = 0x415243

        fun schedule(context: Context) {
            val scheduler = context.getSystemService(JobScheduler::class.java)
            if (scheduler.getPendingJob(ID) != null) return
            scheduler.schedule(JobInfo.Builder(ID, ComponentName(context, RuleUpdateJob::class.java))
                .setRequiredNetworkType(JobInfo.NETWORK_TYPE_ANY)
                .setPeriodic(TimeUnit.DAYS.toMillis(1))
                .setPersisted(true)
                .build())
        }
    }

    private var active: JobParameters? = null

    override fun onStartJob(params: JobParameters): Boolean {
        if (!AndroidRuntime.usageAcknowledged(this)) return false
        active = params
        AndroidRuntime.run(this, "refreshRules") { success ->
            if (active === params) {
                active = null
                jobFinished(params, !success)
            }
        }
        return true
    }

    override fun onStopJob(params: JobParameters): Boolean {
        active = null
        return true
    }
}
