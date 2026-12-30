package studio.collage.collageapp

import java.io.File
import java.io.RandomAccessFile

/** Rewrites, in place, the creation time an MP4 carries in its header. */
object Mp4CreationTime {
    /** MP4 counts seconds from 1904; this is 1970 on that clock. */
    private const val EPOCH_1904_TO_1970 = 2_082_844_800L

    fun write(file: File, millis: Long) {
        RandomAccessFile(file, "rw").use { mp4 ->
            val moov = findBox(mp4, "moov", 0, mp4.length()) ?: return
            val mvhd = findBox(mp4, "mvhd", moov.first, moov.last + 1) ?: return
            mp4.seek(mvhd.first)
            val version = mp4.readUnsignedByte()
            mp4.skipBytes(3) // flags
            val seconds = millis / 1000 + EPOCH_1904_TO_1970
            if (version == 1) mp4.writeLong(seconds) else mp4.writeInt(seconds.toInt())
        }
    }

    /** The CONTENT range of the first [type] box between [from] and [until]. */
    private fun findBox(mp4: RandomAccessFile, type: String, from: Long, until: Long): LongRange? {
        var at = from
        while (at + 8 <= until) {
            mp4.seek(at)
            var size = mp4.readInt().toLong() and 0xFFFFFFFFL
            val name = ByteArray(4).also(mp4::readFully).toString(Charsets.US_ASCII)
            var header = 8
            if (size == 1L) {
                size = mp4.readLong()
                header = 16
            } else if (size == 0L) {
                size = until - at
            }
            if (size < header) return null
            if (name == type) return at + header until at + size
            at += size
        }
        return null
    }
}
