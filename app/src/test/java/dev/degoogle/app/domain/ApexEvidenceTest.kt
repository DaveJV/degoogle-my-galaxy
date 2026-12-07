package dev.degoogle.app.domain

import org.junit.Assert.assertTrue
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Test

class ApexEvidenceTest {
    @Test
    fun membershipSurvivesUnresolvedFactoryPath() {
        val info = PackageLocator.parse(
            packageName = "com.google.android.gms",
            pmPathOutput = "package:/data/app/example/base.apk",
            dumpsysOutput = "apexModuleName=com.google.android.gmssystem",
        )
        assertNull(info.originalSystemPath)
        assertTrue(info.hasApexEvidence)
    }

    @Test
    fun nullModuleIsNotApexEvidence() {
        val info = PackageLocator.parse(
            packageName = "com.google.android.gms",
            pmPathOutput = "package:/product/priv-app/GmsCore/base.apk",
            dumpsysOutput = "apexModuleName=null",
        )
        assertFalse(info.hasApexEvidence)
    }

    @Test
    fun backendMembershipSurvivesWithoutPaths() {
        val facts = ProbeParser.parse("DEGOOGLE_GMS_APEX_EVIDENCE=1")
        assertTrue(facts.hasApexEvidence)
        assertFalse(ProbeParser.parse("DEGOOGLE_GMS_APEX_EVIDENCE=0").hasApexEvidence)
    }
}
