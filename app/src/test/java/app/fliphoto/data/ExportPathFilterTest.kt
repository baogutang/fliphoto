package app.fliphoto.data

import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class ExportPathFilterTest {
    @Test
    fun excludesPicturesAndMoviesFliPhotoDirectoriesAndSubdirectories() {
        assertTrue(isAppExportRelativePath("Pictures/FliPhoto/"))
        assertTrue(isAppExportRelativePath("Pictures/FliPhoto"))
        assertTrue(isAppExportRelativePath("/Pictures/FliPhoto/"))
        assertTrue(isAppExportRelativePath("pictures/fliphoto/"))
        assertTrue(isAppExportRelativePath("Pictures\\FliPhoto\\"))
        assertTrue(isAppExportRelativePath("Pictures/FliPhoto/2025/"))

        assertTrue(isAppExportRelativePath("Movies/FliPhoto/"))
        assertTrue(isAppExportRelativePath("Movies/FliPhoto"))
        assertTrue(isAppExportRelativePath("movies/fliphoto/yearbooks/"))
    }

    @Test
    fun keepsUserAlbumsAndLookalikePaths() {
        assertFalse(isAppExportRelativePath(null))
        assertFalse(isAppExportRelativePath(""))
        assertFalse(isAppExportRelativePath("   "))
        assertFalse(isAppExportRelativePath("DCIM/Camera/"))
        assertFalse(isAppExportRelativePath("Pictures/Screenshots/"))
        assertFalse(isAppExportRelativePath("Movies/"))
        assertFalse(isAppExportRelativePath("Pictures/FliPhoto2/"))
        assertFalse(isAppExportRelativePath("Pictures/FliPhotoBackup/"))
        assertFalse(isAppExportRelativePath("Movies/FliPhotoArchive/"))
        assertFalse(isAppExportRelativePath("DCIM/FliPhoto/"))
        assertFalse(isAppExportRelativePath("Download/Pictures/FliPhoto/"))
    }
}
