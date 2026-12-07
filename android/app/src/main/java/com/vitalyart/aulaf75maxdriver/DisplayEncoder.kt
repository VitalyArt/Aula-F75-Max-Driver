package com.vitalyart.aulaf75maxdriver

import android.content.Context
import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.ImageDecoder
import android.graphics.Movie
import android.graphics.Paint
import android.graphics.Rect
import android.graphics.RectF
import android.net.Uri
import java.nio.ByteBuffer
import kotlin.math.ceil
import kotlin.math.max
import kotlin.math.min

object DisplayEncoder {
    fun previewImage(context: Context, uri: Uri, fitMode: ScreenFitMode, crop: PhotoCrop? = null): Bitmap {
        if (crop != null) {
            val photo = loadPhoto(context, uri)
            val rendered = try { renderFrame(photo, fitMode, crop) } finally { photo.recycle() }
            return try { decodePreview(rendered) } finally { rendered.recycle() }
        }
        val source = ImageDecoder.createSource(context.contentResolver, uri)
        val bitmap = ImageDecoder.decodeBitmap(source) { decoder, info, _ ->
            decoder.allocator = ImageDecoder.ALLOCATOR_SOFTWARE
            val scale = min(1.0, 512.0 / max(info.size.width, info.size.height))
            decoder.setTargetSize(max(1, (info.size.width * scale).toInt()), max(1, (info.size.height * scale).toInt()))
        }
        return renderFrame(bitmap, fitMode).also { bitmap.recycle() }
    }

    fun loadPhoto(context: Context, uri: Uri, limit: Int? = null): Bitmap =
        ImageDecoder.decodeBitmap(ImageDecoder.createSource(context.contentResolver, uri)) { decoder, info, _ ->
            require(!info.isAnimated && info.mimeType != "image/gif") { "Choose a still photo." }
            decoder.allocator = ImageDecoder.ALLOCATOR_SOFTWARE
            if (limit != null) {
                val scale = min(1.0, limit.toDouble() / max(info.size.width, info.size.height))
                decoder.setTargetSize(max(1, (info.size.width * scale).toInt()), max(1, (info.size.height * scale).toInt()))
            }
        }

    fun encodeImage(context: Context, uri: Uri, fitMode: ScreenFitMode, crop: PhotoCrop? = null): EncodedDisplayStream {
        val frames = if (crop != null) listOf(FrameData(loadPhoto(context, uri), 100)) else {
            val bytes = context.contentResolver.openInputStream(uri)?.use { it.readBytes() }
                ?: throw AulaError.ImageLoadFailed(uri.lastPathSegment ?: "selected file")
            decodeFrames(context, uri, bytes)
        }
        val frameCount = min(frames.size, AulaConstants.maxFrames)
        val payloadLength = AulaConstants.headerLength + frameCount * AulaConstants.frameBytes
        val chunkCount = ceil(payloadLength.toDouble() / AulaConstants.chunkLength.toDouble()).toInt()
        val stream = ByteArray(chunkCount * AulaConstants.chunkLength)

        stream[0] = frameCount.toByte()
        for (index in 0 until frameCount) {
            stream[1 + index] = delayByte(frames[index].delayMillis)
        }

        for (frameIndex in 0 until frameCount) {
            val frame = frames[frameIndex]
            val rendered = renderFrame(frame.bitmap, fitMode, crop)
            val offset = AulaConstants.headerLength + frameIndex * AulaConstants.frameBytes
            encodeRgb565(rendered, stream, offset)
            rendered.recycle()
            frame.bitmap.recycle()
        }

        return EncodedDisplayStream(stream, frameCount, chunkCount)
    }

    private fun decodeFrames(context: Context, uri: Uri, bytes: ByteArray): List<FrameData> {
        val mimeType = context.contentResolver.getType(uri).orEmpty().lowercase()
        val isGif = mimeType.contains("gif") || isGif(bytes)
        return if (isGif) {
            decodeGifFrames(bytes)
        } else {
            listOf(FrameData(decodeBitmap(bytes), 100))
        }
    }

    private fun decodeBitmap(bytes: ByteArray): Bitmap {
        val source = ImageDecoder.createSource(ByteBuffer.wrap(bytes))
        val bitmap = ImageDecoder.decodeBitmap(source) { decoder, _, _ ->
            decoder.isMutableRequired = false
            decoder.allocator = ImageDecoder.ALLOCATOR_SOFTWARE
        }
        return bitmap.copy(Bitmap.Config.ARGB_8888, false)
    }

    private fun decodeGifFrames(bytes: ByteArray): List<FrameData> {
        val movie = Movie.decodeByteArray(bytes, 0, bytes.size)
            ?: return listOf(FrameData(decodeBitmap(bytes), 100))

        val duration = max(movie.duration(), 100)
        val frameStep = 100
        val frameCount = min(AulaConstants.maxFrames, max(1, (duration + frameStep - 1) / frameStep))
        val width = max(movie.width(), 1)
        val height = max(movie.height(), 1)

        return (0 until frameCount).map { index ->
            val bitmap = Bitmap.createBitmap(width, height, Bitmap.Config.ARGB_8888)
            val canvas = Canvas(bitmap)
            movie.setTime(index * frameStep)
            movie.draw(canvas, 0f, 0f)
            FrameData(bitmap, frameStep)
        }
    }

    private fun renderFrame(bitmap: Bitmap, fitMode: ScreenFitMode, crop: PhotoCrop? = null): Bitmap {
        val target = Bitmap.createBitmap(
            AulaConstants.displayWidth,
            AulaConstants.displayHeight,
            Bitmap.Config.ARGB_8888
        )
        val canvas = Canvas(target)
        canvas.drawColor(android.graphics.Color.BLACK)

        val sourceRect = crop?.bounds(bitmap.width, bitmap.height)?.let {
            Rect(it.x, it.y, it.x + it.side, it.y + it.side)
        } ?: Rect(0, 0, bitmap.width, bitmap.height)
        val destRect: RectF = when (if (crop == null) fitMode else ScreenFitMode.STRETCH) {
            ScreenFitMode.STRETCH -> RectF(0f, 0f, AulaConstants.displayWidth.toFloat(), AulaConstants.displayHeight.toFloat())
            ScreenFitMode.CONTAIN, ScreenFitMode.COVER -> {
                val scaleX = AulaConstants.displayWidth.toFloat() / bitmap.width.toFloat()
                val scaleY = AulaConstants.displayHeight.toFloat() / bitmap.height.toFloat()
                val scale = if (fitMode == ScreenFitMode.CONTAIN) min(scaleX, scaleY) else max(scaleX, scaleY)
                val width = bitmap.width * scale
                val height = bitmap.height * scale
                val left = (AulaConstants.displayWidth - width) / 2.0f
                val top = (AulaConstants.displayHeight - height) / 2.0f
                RectF(left, top, left + width, top + height)
            }
        }

        val paint = Paint(Paint.FILTER_BITMAP_FLAG).apply {
            isFilterBitmap = true
        }
        canvas.drawBitmap(bitmap, sourceRect, destRect, paint)
        return target
    }

    private fun decodePreview(rendered: Bitmap): Bitmap {
        val bytes = ByteArray(rendered.width * rendered.height * 2)
        encodeRgb565(rendered, bytes, 0)
        val pixels = IntArray(bytes.size / 2) { index ->
            val value = (bytes[index * 2].toInt() and 255) or ((bytes[index * 2 + 1].toInt() and 255) shl 8)
            val red = value shr 11
            val green = value shr 5 and 63
            val blue = value and 31
            android.graphics.Color.rgb((red shl 3) or (red shr 2), (green shl 2) or (green shr 4), (blue shl 3) or (blue shr 2))
        }
        return Bitmap.createBitmap(pixels, rendered.width, rendered.height, Bitmap.Config.ARGB_8888)
    }

    private fun encodeRgb565(bitmap: Bitmap, stream: ByteArray, offset: Int) {
        val pixels = IntArray(bitmap.width * bitmap.height)
        bitmap.getPixels(pixels, 0, bitmap.width, 0, 0, bitmap.width, bitmap.height)
        for (index in pixels.indices) {
            val color = pixels[index]
            val red = (color shr 16) and 0xff
            val green = (color shr 8) and 0xff
            val blue = color and 0xff
            val pixel = ((red shr 3) shl 11) or ((green shr 2) shl 5) or (blue shr 3)
            stream[offset + index * 2] = (pixel and 0xff).toByte()
            stream[offset + index * 2 + 1] = ((pixel shr 8) and 0xff).toByte()
        }
    }

    private fun delayByte(delayMillis: Int): Byte {
        val normalized = if (delayMillis <= 0) 10 else delayMillis
        val value = ((normalized / 1000.0) * 500.0).toInt().coerceIn(1, 255)
        return value.toByte()
    }

    private fun isGif(bytes: ByteArray): Boolean {
        return bytes.size >= 6 &&
            bytes[0] == 'G'.code.toByte() &&
            bytes[1] == 'I'.code.toByte() &&
            bytes[2] == 'F'.code.toByte()
    }

    private data class FrameData(
        val bitmap: Bitmap,
        val delayMillis: Int
    )
}
