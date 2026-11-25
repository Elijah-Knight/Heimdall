package com.heimdall.heimdall_mobile

import android.content.Context
import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyPermanentlyInvalidatedException
import android.security.keystore.KeyProperties
import android.util.Base64
import java.security.KeyStore
import java.security.GeneralSecurityException
import javax.crypto.Cipher
import javax.crypto.KeyGenerator
import javax.crypto.SecretKey
import javax.crypto.spec.GCMParameterSpec

/** Only ciphertext/IV enter preferences. The nonexportable AES key stays in AndroidKeyStore. */
class SecureSettingsStore(context: Context, private val alias: String = "heimdall.auth.v1", preferencesName: String = "heimdall") {
    private val preferences = context.getSharedPreferences(preferencesName, Context.MODE_PRIVATE)
    private val aad = "heimdall.auth_token.v1".toByteArray(Charsets.UTF_8)

    private fun existingKey(): SecretKey? {
        val store = KeyStore.getInstance("AndroidKeyStore").apply { load(null) }
        return store.getKey(alias, null) as? SecretKey
    }

    private fun encryptionKey(): SecretKey = existingKey() ?: KeyGenerator.getInstance(
        KeyProperties.KEY_ALGORITHM_AES, "AndroidKeyStore"
    ).apply {
        init(KeyGenParameterSpec.Builder(alias, KeyProperties.PURPOSE_ENCRYPT or KeyProperties.PURPOSE_DECRYPT)
            .setKeySize(256)
            .setBlockModes(KeyProperties.BLOCK_MODE_GCM)
            .setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE)
            .setRandomizedEncryptionRequired(true)
            .build())
    }.generateKey()

    private fun encrypt(token: String): String {
        val cipher = Cipher.getInstance("AES/GCM/NoPadding")
        try {
            cipher.init(Cipher.ENCRYPT_MODE, encryptionKey())
        } catch (_: KeyPermanentlyInvalidatedException) {
            // Only an explicit save of a newly entered token may replace a lost key.
            KeyStore.getInstance("AndroidKeyStore").apply { load(null); deleteEntry(alias) }
            cipher.init(Cipher.ENCRYPT_MODE, encryptionKey())
        }
        cipher.updateAAD(aad)
        val encrypted = cipher.doFinal(token.toByteArray(Charsets.UTF_8))
        return "v1:" + Base64.encodeToString(cipher.iv, Base64.NO_WRAP) + ":" +
            Base64.encodeToString(encrypted, Base64.NO_WRAP)
    }

    private fun decrypt(value: String): String {
        val parts = value.split(':')
        if (parts.size != 3 || parts[0] != "v1" || value.length > 1024) throw GeneralSecurityException()
        val iv = Base64.decode(parts[1], Base64.NO_WRAP)
        if (iv.size != 12) throw GeneralSecurityException()
        val cipher = Cipher.getInstance("AES/GCM/NoPadding")
        cipher.init(Cipher.DECRYPT_MODE, existingKey() ?: throw GeneralSecurityException(), GCMParameterSpec(128, iv))
        cipher.updateAAD(aad)
        val token = String(cipher.doFinal(Base64.decode(parts[2], Base64.NO_WRAP)), Charsets.UTF_8)
        if (!Regex("[0-9a-f]{64}").matches(token)) throw GeneralSecurityException()
        return token
    }

    @Synchronized
    fun load(): Map<String, Any?> {
        val encrypted = preferences.getString("api_token_encrypted", null)
        var credentialError = false
        val token = if (encrypted == null) "" else try {
            decrypt(encrypted)
        } catch (_: Exception) {
            credentialError = true
            "" // Never fall back to a plaintext preference or return ciphertext.
        }
        return mapOf(
            "api_base_url" to preferences.getString("api_base_url", null),
            "refresh_seconds" to preferences.getInt("refresh_seconds", 5),
            "auth_token" to token,
            "credential_error" to credentialError
        )
    }

    @Synchronized
    fun save(url: String, interval: Int, token: String): Boolean {
        require(interval in 2..300 && Regex("[0-9a-f]{64}").matches(token))
        val encrypted = encrypt(token) // Encryption failure aborts the entire save.
        return preferences.edit().putString("api_base_url", url)
            .putInt("refresh_seconds", interval).putString("api_token_encrypted", encrypted)
            .remove("auth_token").remove("api_token").commit()
    }
}
