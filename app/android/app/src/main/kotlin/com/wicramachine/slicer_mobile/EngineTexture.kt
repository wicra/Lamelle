package com.wicramachine.slicer_mobile

import android.view.Surface
import io.flutter.view.TextureRegistry

/** Implemented in engine/src/android.cpp. */
object EngineTexture {
    init {
        System.loadLibrary("slicer_engine")
    }

    @JvmStatic
    external fun attach(engine: Long, surface: Surface?, width: Int, height: Int): Boolean
}

/** The Flutter texture that the 3D view of the engine draws into. */
class PlateTexture(registry: TextureRegistry, private val engine: Long, private var width: Int, private var height: Int) :
    TextureRegistry.SurfaceProducer.Callback {
    private val producer = registry.createSurfaceProducer()

    init {
        producer.setSize(width, height)
        producer.setCallback(this)
        onSurfaceAvailable()
    }

    val id: Long get() = producer.id()

    fun resize(width: Int, height: Int) {
        this.width = width
        this.height = height
        producer.setSize(width, height)
        onSurfaceAvailable()
    }

    override fun onSurfaceAvailable() {
        EngineTexture.attach(engine, producer.surface, width, height)
    }

    /** Android takes the memory back while the app is hidden. */
    override fun onSurfaceCleanup() {
        EngineTexture.attach(engine, null, 0, 0)
    }

    fun release() {
        onSurfaceCleanup()
        producer.release()
    }
}
