package com.yueying.bandai_clean.core;

import android.security.keystore.KeyGenParameterSpec;
import android.security.keystore.KeyProperties;

import java.nio.charset.Charset;
import java.security.KeyStore;
import java.util.Base64;

import javax.crypto.Cipher;
import javax.crypto.KeyGenerator;
import javax.crypto.SecretKey;
import javax.crypto.spec.GCMParameterSpec;

/**
 * 供应商 API Key 的落盘加密：AndroidKeyStore 里的 AES-256-GCM 密钥加密，
 * 密文格式 `enc:v1:<base64(iv + ciphertext)>`，存进 providers JSON 的 key 字段。
 *
 * 兼容口径：
 *   · decrypt 遇到无前缀的值原样返回——老版本存的明文 Key、JVM 测试种子
 *     都靠这条直通；迁移（MainActivity 启动时）会把明文逐个加密掉。
 *   · encrypt 遇到已是 enc:v1: 的值原样返回（幂等，导入/重复保存不双重加密）。
 *   · 空 Key 不加密，原样存空串。
 *   · encrypt 失败抛异常，调用方必须中止保存——绝不静默回落存明文。
 *
 * 真正碰 Keystore 的代码在内部类 AndroidCrypto 里，只有加密/解密密文时才加载；
 * 明文直通路径（JVM ReliabilityTest）不触碰任何 Keystore 类。
 */
public final class SecretStore {

    private static final String PREFIX = "enc:v1:";
    private static final Charset UTF8 = Charset.forName("UTF-8");

    public static boolean isEncrypted(String stored) {
        return stored != null && stored.startsWith(PREFIX);
    }

    /** 明文 → enc:v1: 密文。空串原样返回；已是密文原样返回；失败抛 IllegalStateException。 */
    public static String encrypt(String plain) {
        if (plain == null || plain.length() == 0) return "";
        if (isEncrypted(plain)) return plain;
        return PREFIX + Base64.getEncoder().encodeToString(AndroidCrypto.encrypt(plain.getBytes(UTF8)));
    }

    /** enc:v1: 密文 → 明文；无前缀（老明文）原样返回；解密失败抛 IllegalStateException。 */
    public static String decrypt(String stored) {
        if (stored == null || stored.length() == 0) return "";
        if (!isEncrypted(stored)) return stored;
        byte[] raw;
        try {
            raw = Base64.getDecoder().decode(stored.substring(PREFIX.length()));
        } catch (Throwable t) {
            throw new IllegalStateException("Key 密文损坏（base64 解不开）", t);
        }
        return new String(AndroidCrypto.decrypt(raw), UTF8);
    }

    private SecretStore() {
    }

    /** 只在真机上加载：AndroidKeyStore AES-GCM。JVM 测试不会走到这里。 */
    private static final class AndroidCrypto {

        private static final String ALIAS = "bandai_provider_key";
        private static final int IV_BYTES = 12;
        private static final int TAG_BITS = 128;

        static byte[] encrypt(byte[] plain) {
            try {
                Cipher cipher = Cipher.getInstance("AES/GCM/NoPadding");
                cipher.init(Cipher.ENCRYPT_MODE, key());
                byte[] iv = cipher.getIV();
                byte[] ct = cipher.doFinal(plain);
                byte[] out = new byte[iv.length + ct.length];
                System.arraycopy(iv, 0, out, 0, iv.length);
                System.arraycopy(ct, 0, out, iv.length, ct.length);
                return out;
            } catch (Throwable t) {
                throw new IllegalStateException("Key 加密失败（AndroidKeyStore 不可用）", t);
            }
        }

        static byte[] decrypt(byte[] raw) {
            try {
                if (raw == null || raw.length <= IV_BYTES) {
                    throw new IllegalStateException("Key 密文太短");
                }
                byte[] iv = new byte[IV_BYTES];
                System.arraycopy(raw, 0, iv, 0, IV_BYTES);
                Cipher cipher = Cipher.getInstance("AES/GCM/NoPadding");
                cipher.init(Cipher.DECRYPT_MODE, key(), new GCMParameterSpec(TAG_BITS, iv));
                return cipher.doFinal(raw, IV_BYTES, raw.length - IV_BYTES);
            } catch (IllegalStateException e) {
                throw e;
            } catch (Throwable t) {
                throw new IllegalStateException("Key 解密失败（Keystore 密钥可能已失效）", t);
            }
        }

        private static SecretKey key() throws Exception {
            KeyStore ks = KeyStore.getInstance("AndroidKeyStore");
            ks.load(null);
            SecretKey existing = (SecretKey) ks.getKey(ALIAS, null);
            if (existing != null) return existing;
            KeyGenerator gen = KeyGenerator.getInstance(KeyProperties.KEY_ALGORITHM_AES, "AndroidKeyStore");
            gen.init(new KeyGenParameterSpec.Builder(ALIAS,
                    KeyProperties.PURPOSE_ENCRYPT | KeyProperties.PURPOSE_DECRYPT)
                    .setBlockModes(KeyProperties.BLOCK_MODE_GCM)
                    .setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE)
                    .setKeySize(256)
                    .build());
            return gen.generateKey();
        }
    }
}
