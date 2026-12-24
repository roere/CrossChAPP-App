package de.koenigsforst.bni_app

import android.content.Context
import androidx.work.BackoffPolicy
import androidx.work.Constraints
import androidx.work.ExistingPeriodicWorkPolicy
import androidx.work.NetworkType
import androidx.work.PeriodicWorkRequestBuilder
import androidx.work.WorkManager
import androidx.work.Worker
import androidx.work.WorkerParameters
import java.io.IOException
import java.util.concurrent.TimeUnit

class UpdateWorker(context: Context, params: WorkerParameters) : Worker(context, params) {
    override fun doWork(): Result = try {
        if (!BuildConfig.F_DROID_VARIANT) UpdateRepository(applicationContext).checkForUpdate(force = runAttemptCount > 0)
        Result.success()
    } catch (_: IOException) {
        if (runAttemptCount < 2) Result.retry() else Result.success()
    } catch (_: Exception) {
        // Invalid/unavailable manifests do not interrupt the app or cause a retry loop.
        Result.success()
    }

    companion object {
        const val WORK_NAME = "bni-cloud-update-check"

        fun schedule(context: Context) {
            if (BuildConfig.F_DROID_VARIANT) {
                WorkManager.getInstance(context).cancelUniqueWork(WORK_NAME)
                return
            }
            val request = PeriodicWorkRequestBuilder<UpdateWorker>(12, TimeUnit.HOURS)
                .setConstraints(Constraints.Builder().setRequiredNetworkType(NetworkType.CONNECTED).build())
                .setBackoffCriteria(BackoffPolicy.EXPONENTIAL, 30, TimeUnit.MINUTES)
                .addTag(WORK_NAME)
                .build()
            WorkManager.getInstance(context).enqueueUniquePeriodicWork(
                WORK_NAME, ExistingPeriodicWorkPolicy.UPDATE, request)
        }
    }
}
