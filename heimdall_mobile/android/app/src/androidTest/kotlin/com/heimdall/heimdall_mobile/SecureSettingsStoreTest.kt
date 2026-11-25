package com.heimdall.heimdall_mobile

import android.content.Context
import android.util.Base64
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import org.junit.After
import org.junit.Before
import org.junit.Test
import org.junit.Assert.*
import org.junit.runner.RunWith
import java.security.KeyStore
import java.util.UUID

@RunWith(AndroidJUnit4::class)
class SecureSettingsStoreTest {
    private lateinit var context: Context
    private lateinit var alias: String
    private lateinit var preferencesName: String
    private val token = "a38f02c7b19de640d8e3b5710f2a9c46b760e5d291ac38f04b9e027d13c6a58f" // Test only.
    private val url = "https://realm.example.com"

    @Before fun setUp() {
        context = InstrumentationRegistry.getInstrumentation().targetContext
        alias = "heimdall.test." + UUID.randomUUID()
        preferencesName = alias
    }

    @After fun tearDown() {
        context.getSharedPreferences(preferencesName, Context.MODE_PRIVATE).edit().clear().commit()
        KeyStore.getInstance("AndroidKeyStore").apply { load(null); deleteEntry(alias) }
    }

    private fun storage() = SecureSettingsStore(context, alias, preferencesName)
    private fun preferences() = context.getSharedPreferences(preferencesName, Context.MODE_PRIVATE)

    @Test fun credentialsPersistEncryptedAcrossInstances() {
        assertTrue(storage().save(url, 15, token))
        val loaded = storage().load()
        assertEquals(token, loaded["auth_token"])
        assertEquals(url, loaded["api_base_url"])
        assertEquals(15, loaded["refresh_seconds"])
        assertFalse(preferences().all.values.any { it.toString().contains(token) })
        val key = KeyStore.getInstance("AndroidKeyStore").apply { load(null) }.getKey(alias, null)
        assertNull(key.encoded)
    }

    @Test fun eachSaveUsesNewRandomizedCiphertext() {
        storage().save(url, 5, token)
        val first = preferences().getString("api_token_encrypted", null)
        storage().save(url, 5, token)
        assertNotEquals(first, preferences().getString("api_token_encrypted", null))
        assertEquals(token, storage().load()["auth_token"])
    }

    @Test fun tamperingFailsClosedWithoutPlaintextFallback() {
        storage().save(url, 5, token)
        val parts = preferences().getString("api_token_encrypted", null)!!.split(':')
        val bytes = Base64.decode(parts[2], Base64.NO_WRAP)
        bytes[0] = (bytes[0].toInt() xor 1).toByte()
        preferences().edit().putString("api_token_encrypted", parts[0] + ":" + parts[1] + ":" + Base64.encodeToString(bytes, Base64.NO_WRAP))
            .putString("auth_token", token).commit()
        val loaded = storage().load()
        assertEquals("", loaded["auth_token"])
        assertEquals(true, loaded["credential_error"])
        assertEquals(url, loaded["api_base_url"])
    }

    @Test fun lostKeyRequiresExplicitCredentialReentry() {
        storage().save(url, 5, token)
        KeyStore.getInstance("AndroidKeyStore").apply { load(null); deleteEntry(alias) }
        assertEquals("", storage().load()["auth_token"])
        assertEquals(true, storage().load()["credential_error"])
        assertTrue(storage().save(url, 5, token))
        assertEquals(token, storage().load()["auth_token"])
    }
}
