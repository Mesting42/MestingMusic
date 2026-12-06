package com.ryanheise.just_audio;

import android.content.Context;
import android.hardware.Sensor;
import android.hardware.SensorEvent;
import android.hardware.SensorEventListener;
import android.hardware.SensorManager;
import android.os.Handler;
import android.os.HandlerThread;
import android.os.Build;
import java.util.ArrayList;
import java.util.HashSet;
import java.util.Set;

/** Shares one pose stream across the active and prepared audio players.
 * Sensor data is sampled on a worker thread only while A12 has subscribers;
 * callbacks publish angles, never native handles or PCM buffers. */
final class KugouSpaceOrientation implements SensorEventListener {
    private static final Set<KugouPcmAudioProcessor> subscribers = new HashSet<>();
    private static KugouSpaceOrientation current;
    private final SensorManager sensors;
    private final HandlerThread thread;
    private final Handler worker;
    private final KugouSpacePose pose = new KugouSpacePose();
    private final float[] acceleration = new float[3], magnetic = new float[3];
    private final float[] rotation = new float[9], inclination = new float[9];
    private final float[] orientation = new float[3];
    private float[] vector;
    private boolean vectorRegistered, scheduled;
    private volatile boolean closed;
    private float angle;

    static synchronized void setActive(Context context, KugouPcmAudioProcessor processor, boolean active) {
        if (active) {
            if (!subscribers.add(processor)) return;
            if (current == null) current = new KugouSpaceOrientation(context.getApplicationContext());
            processor.spaceAngleChanged(current.angle);
        } else {
            subscribers.remove(processor);
            if (subscribers.isEmpty() && current != null) {
                current.close();
                current = null;
            }
        }
    }

    private KugouSpaceOrientation(Context context) {
        sensors = (SensorManager) context.getSystemService(Context.SENSOR_SERVICE);
        thread = new HandlerThread("MestingSpacePose");
        thread.start();
        worker = new Handler(thread.getLooper());
        try {
            Sensor magnet = sensors == null ? null : sensors.getDefaultSensor(Sensor.TYPE_MAGNETIC_FIELD);
            Sensor accelerometer = sensors == null ? null : sensors.getDefaultSensor(Sensor.TYPE_ACCELEROMETER);
            Sensor rotationVector = sensors == null ? null : sensors.getDefaultSensor(Sensor.TYPE_ROTATION_VECTOR);
            // The pinned official owner explicitly excludes this handset's
            // auto mode and this Huawei rotation-vector implementation.
            if ("OPPO".equalsIgnoreCase(Build.BRAND) && "OPPO R9m".equalsIgnoreCase(Build.MODEL)) {
                close(); return;
            }
            if ("HUAWEI".equalsIgnoreCase(Build.BRAND) && "HUAWEI MT7-TL00".equalsIgnoreCase(Build.MODEL)) {
                rotationVector = null;
            }
            // The official path requires magnetic data, including when a
            // rotation-vector sensor supplies its orientation matrix.
            if (magnet == null || (rotationVector == null && accelerometer == null)) {
                close(); return;
            }
            if (!sensors.registerListener(this, magnet, SensorManager.SENSOR_DELAY_UI, worker)) {
                close(); return;
            }
            if (accelerometer != null) sensors.registerListener(this, accelerometer, SensorManager.SENSOR_DELAY_UI, worker);
            if (rotationVector != null) vectorRegistered = sensors.registerListener(this,
                    rotationVector, SensorManager.SENSOR_DELAY_UI, worker);
        } catch (RuntimeException error) {
            // A device without usable sensors retains the official zero-angle
            // scene. Sensor availability must never interrupt audio playback.
            close();
        }
    }

    @Override public void onSensorChanged(SensorEvent event) {
        if (closed) return;
        int type = event.sensor.getType();
        if (event.values.length < 3) return;
        if (type == Sensor.TYPE_ACCELEROMETER) System.arraycopy(event.values, 0, acceleration, 0, 3);
        else if (type == Sensor.TYPE_MAGNETIC_FIELD) System.arraycopy(event.values, 0, magnetic, 0, 3);
        else if (type == Sensor.TYPE_ROTATION_VECTOR) {
            vector = new float[Math.min(4, event.values.length)];
            System.arraycopy(event.values, 0, vector, 0, vector.length);
        } else return;
        if (!scheduled) {
            scheduled = true;
            worker.postDelayed(this::update, 30);
        }
    }

    private void update() {
        scheduled = false;
        if (closed || !SensorManager.getRotationMatrix(rotation, inclination, acceleration, magnetic)) return;
        if (vectorRegistered && vector != null) SensorManager.getRotationMatrixFromVector(rotation, vector);
        SensorManager.getOrientation(rotation, orientation);
        float next = pose.update((float) Math.toDegrees(orientation[0]),
                (float) Math.toDegrees(orientation[1]), (float) Math.toDegrees(orientation[2]));
        synchronized (KugouSpaceOrientation.class) {
            if (current != this || closed || next == angle) return;
            angle = next;
            for (KugouPcmAudioProcessor processor : new ArrayList<>(subscribers)) processor.spaceAngleChanged(next);
        }
    }

    @Override public void onAccuracyChanged(Sensor sensor, int accuracy) {}

    private void close() {
        if (closed) return;
        closed = true;
        try {
            if (sensors != null) sensors.unregisterListener(this);
        } finally {
            worker.removeCallbacksAndMessages(null);
            thread.quitSafely();
        }
    }
}
