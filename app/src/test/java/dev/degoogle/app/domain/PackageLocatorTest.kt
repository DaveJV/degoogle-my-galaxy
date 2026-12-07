package dev.degoogle.app.domain

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class PackageLocatorTest {
    @Test
    fun `split APKs e caminho de sistema são preservados`() {
        val info = PackageLocator.parse(
            packageName = "com.google.android.gms",
            pmPathOutput = """
                package:/product/priv-app/GmsCore/base.apk
                package:/product/priv-app/GmsCore/split_config.arm64_v8a.apk
            """.trimIndent(),
            realPaths = mapOf("/product/priv-app/GmsCore/base.apk" to "/product/priv-app/GmsCore/base.apk"),
            filesystemType = "erofs",
            backingPartition = "/dev/block/dm-1",
        )
        assertEquals("/product/priv-app/GmsCore/base.apk", info.activeCodePath)
        assertEquals("/product/priv-app/GmsCore/base.apk", info.originalSystemPath)
        assertEquals("/product/priv-app/GmsCore", info.targetDirectory)
        assertEquals(1, info.splitApks.size)
        assertEquals("erofs", info.filesystemType)
        assertTrue(info.safeTarget)
        assertFalse(info.hasDataUpdate)
    }

    @Test
    fun `update em data app é reportado sem ser tratado como sistema`() {
        val info = PackageLocator.parse(
            packageName = "com.google.android.gms",
            pmPathOutput = "package:/data/app/~~abc/com.google.android.gms/base.apk",
            dumpsysOutput = "codePath=/data/app/~~abc/com.google.android.gms",
        )
        assertFalse(info.hasDataUpdate)
        assertFalse(info.safeTarget)
        assertEquals(null, info.originalSystemPath)
    }

    @Test
    fun `updated system app requires validated stock metadata`() {
        val info = PackageLocator.parse(
            packageName = "com.google.android.gms",
            pmPathOutput = "package:/data/app/~~abc/com.google.android.gms/base.apk",
            dumpsysOutput = "codePath=/data/app/~~abc/com.google.android.gms UPDATED_SYSTEM_APP systemCodePath=/product/priv-app/GmsCore/base.apk",
        )
        assertTrue(info.hasDataUpdate)
        assertEquals("/product/priv-app/GmsCore/base.apk", info.originalSystemPath)
        assertEquals("/product/priv-app/GmsCore", info.targetDirectory)
        assertTrue(info.safeTarget)
    }

    @Test
    fun `path com traversal é rejeitado`() {
        val info = PackageLocator.parse(
            packageName = "com.android.vending",
            pmPathOutput = "package:/product/priv-app/../data/local/tmp/base.apk",
        )
        assertFalse(info.safeTarget)
        assertFalse(PackageLocator.isAllowedSystemPath("/product/priv-app/../foo"))
    }

    @Test
    fun `raízes OEM são aceitas e raiz de partição não`() {
        listOf("/vendor/app/GmsCore/base.apk", "/odm/priv-app/GmsCore/base.apk", "/my_product/app/GmsCore/base.apk", "/mi_ext/priv-app/GmsCore/base.apk")
            .forEach { assertTrue(PackageLocator.isAllowedSystemPath(it)) }
        assertFalse(PackageLocator.isAllowedSystemPath("/vendor"))
        assertFalse(PackageLocator.isAllowedSystemPath("/vendor/app"))
    }

    @Test
    fun `packages xml fornece alvo de sistema quando update esconde o caminho`() {
        val info = PackageLocator.parse(
            packageName = "com.google.android.gms",
            pmPathOutput = "package:/data/app/~~abc/com.google.android.gms/base.apk",
            dumpsysOutput = "UPDATED_SYSTEM_APP codePath=/data/app/~~abc/com.google.android.gms",
            packagesXml = "<updated-package name=\"com.google.android.gms\" codePath=\"/vendor/priv-app/GmsCore\" />",
        )
        assertTrue(info.hasDataUpdate)
        assertEquals("/vendor/priv-app/GmsCore/base.apk", info.originalSystemPath)
        assertEquals("/vendor/priv-app/GmsCore", info.targetDirectory)
        assertTrue(info.safeTarget)
    }
    @Test
    fun `Android 17 GMS APEX target is recognized narrowly`() {
        val target = "/apex/com.google.android.gmssystem/priv-app/PrebuiltGmsCoreVic@362204000"
        val apk = "$target/PrebuiltGmsCoreVic.apk"
        val info = PackageLocator.parse("com.google.android.gms", "package:$apk")
        assertEquals(apk, info.originalSystemPath)
        assertEquals(target, info.targetDirectory)
        assertTrue(info.safeTarget)
        assertFalse(info.copy(packageName = "com.android.vending").safeTarget)
        listOf(
            "/apex/com.google.android.gmssystem/priv-app",
            "/apex/com.google.android.gmssystem/priv-app/OtherApp/base.apk",
            "/apex/com.android.runtime/priv-app/PrebuiltGmsCoreVic/base.apk",
            "$target/../OtherApp/base.apk",
            "$target/nested/base.apk",
        ).forEach { assertFalse(PackageLocator.isAllowedSystemPath(it)) }
    }
    @Test
    fun APEXFactoryPathUnderDataUpdate() {
        val target = "/apex/com.google.android.gmssystem/priv-app/PrebuiltGmsCoreVic@362204000"
        val dump = """
            codePath=/data/app/~~example/com.google.android.gms-example
            pkgFlags=[ SYSTEM UPDATED_SYSTEM_APP ]
            apexModuleName=com.google.android.gmssystem
            codePath=$target
            apexModuleName=com.google.android.gmssystem
        """.trimIndent()
        val active = "package:/data/app/~~example/com.google.android.gms-example/base.apk"
        val info = PackageLocator.parse("com.google.android.gms", active, dump)
        assertTrue(info.hasDataUpdate)
        assertEquals("$target/PrebuiltGmsCoreVic.apk", info.originalSystemPath)
        assertEquals(target, info.targetDirectory)
        assertEquals(null, PackageLocator.parse("com.google.android.gms", active,
            dump + "\ncodePath=${target.replace("362204000", "362204001")}").originalSystemPath)
        assertEquals(null, PackageLocator.parse("com.google.android.gms", active,
            dump.replace("apexModuleName=com.google.android.gmssystem", "")).originalSystemPath)
    }
}
