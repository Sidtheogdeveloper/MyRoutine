package com.example.myroutine

import android.Manifest
import android.content.Context
import android.content.pm.PackageManager
import android.hardware.Sensor
import android.hardware.SensorEvent
import android.hardware.SensorEventListener
import android.hardware.SensorManager
import android.os.Build
import io.flutter.plugin.common.MethodChannel

internal class CardioSteps(private val activity: MainActivity) : SensorEventListener {
    private val sensors = activity.getSystemService(Context.SENSOR_SERVICE) as SensorManager
    private val sensor = sensors.getDefaultSensor(Sensor.TYPE_STEP_DETECTOR)
        ?: sensors.getDefaultSensor(Sensor.TYPE_STEP_COUNTER)
    private var permissionResult: MethodChannel.Result? = null
    private var active = false
    private var baseline: Int? = null
    private var steps = 0

    fun start(result: MethodChannel.Result) {
        if (sensor == null || permissionResult != null) {
            result.success(false)
        } else if (Build.VERSION.SDK_INT >= 29 &&
            activity.checkSelfPermission(Manifest.permission.ACTIVITY_RECOGNITION) != PackageManager.PERMISSION_GRANTED
        ) {
            permissionResult = result
            activity.requestPermissions(arrayOf(Manifest.permission.ACTIVITY_RECOGNITION), permissionRequest)
        } else {
            result.success(startCounting())
        }
    }

    fun permission(granted: Boolean) {
        permissionResult?.success(granted && startCounting())
        permissionResult = null
    }

    private fun startCounting(): Boolean {
        stop()
        steps = 0
        baseline = null
        active = sensor?.let { sensors.registerListener(this, it, SensorManager.SENSOR_DELAY_NORMAL) } == true
        return active
    }

    fun count(): Int? = steps.takeIf { active }

    fun stop(): Int? {
        val finalCount = count()
        sensors.unregisterListener(this)
        active = false
        return finalCount
    }

    fun close() {
        permissionResult?.success(false)
        permissionResult = null
        stop()
    }

    override fun onSensorChanged(event: SensorEvent) {
        if (!active) return
        if (event.sensor.type == Sensor.TYPE_STEP_DETECTOR) {
            steps++
        } else {
            val total = event.values[0].toInt()
            baseline?.let { previous -> steps += (total - previous).coerceAtLeast(0) }
            baseline = total
        }
    }

    override fun onAccuracyChanged(sensor: Sensor?, accuracy: Int) = Unit

    companion object {
        const val permissionRequest = 45
    }
}
