package com.it_nomads.fluttersecurestorage;

import android.security.keystore.KeyGenParameterSpec;
import java.io.InputStream;
import java.io.OutputStream;
import java.security.AlgorithmParameters;
import java.security.GeneralSecurityException;
import java.security.InvalidAlgorithmParameterException;
import java.security.InvalidKeyException;
import java.security.Key;
import java.security.KeyPair;
import java.security.KeyPairGenerator;
import java.security.KeyPairGeneratorSpi;
import java.security.KeyStoreSpi;
import java.security.NoSuchAlgorithmException;
import java.security.Provider;
import java.security.PublicKey;
import java.security.SecureRandom;
import java.security.Security;
import java.security.cert.Certificate;
import java.security.spec.AlgorithmParameterSpec;
import java.util.Collections;
import java.util.Date;
import java.util.Enumeration;
import java.util.HashMap;
import java.util.HashSet;
import java.util.Map;
import java.util.Set;
import javax.crypto.Cipher;
import javax.crypto.CipherSpi;

public final class FakeKeystore {
    static final Map<String, KeyPair> pairs = new HashMap<>();
    static final Set<Integer> falseKeyAnswers = new HashSet<>();
    static final Set<Integer> falseCertificateAnswers = new HashSet<>();
    static boolean hasNoCertificates;
    static int keyLookups;
    static int certificateLookups;
    static int created;
    static int deleted;
    static int failingUnwraps;

    static void install() {
        Security.addProvider(new KeystoreProvider());
        Security.addProvider(new CipherProvider());
    }

    static void reset() {
        pairs.clear();
        created = 0;
        deleted = 0;
        hasNoCertificates = false;
        answerTruthfully();
    }

    static void answerTruthfully() {
        falseKeyAnswers.clear();
        falseCertificateAnswers.clear();
        keyLookups = 0;
        certificateLookups = 0;
        failingUnwraps = 0;
    }

    static final class KeystoreProvider extends Provider {
        KeystoreProvider() {
            super("AndroidKeyStore", "1", "in memory");
            put("KeyStore.AndroidKeyStore", Store.class.getName());
            put("KeyPairGenerator.RSA", Generator.class.getName());
        }
    }

    static final class CipherProvider extends Provider {
        CipherProvider() {
            super("AndroidKeyStoreBCWorkaround", "1", "in memory");
            put("Cipher.RSA/ECB/OAEPPadding", Oaep.class.getName());
        }
    }

    static final class PublicKeyCertificate extends Certificate {
        private final PublicKey key;

        PublicKeyCertificate(PublicKey key) {
            super("X.509");
            this.key = key;
        }

        @Override
        public byte[] getEncoded() {
            return key.getEncoded();
        }

        @Override
        public void verify(PublicKey signer) {}

        @Override
        public void verify(PublicKey signer, String provider) {}

        @Override
        public String toString() {
            return "certificate";
        }

        @Override
        public PublicKey getPublicKey() {
            return key;
        }
    }

    public static final class Generator extends KeyPairGeneratorSpi {
        private String alias;

        @Override
        public void initialize(int size, SecureRandom random) {}

        @Override
        public void initialize(AlgorithmParameterSpec spec, SecureRandom random) {
            alias = ((KeyGenParameterSpec) spec).getKeystoreAlias();
        }

        @Override
        public KeyPair generateKeyPair() {
            try {
                KeyPairGenerator rsa = KeyPairGenerator.getInstance("RSA", "SunRsaSign");
                rsa.initialize(2048);
                KeyPair pair = rsa.generateKeyPair();
                pairs.put(alias, pair);
                hasNoCertificates = false;
                created++;
                return pair;
            } catch (GeneralSecurityException e) {
                throw new IllegalStateException(e);
            }
        }
    }

    public static final class Store extends KeyStoreSpi {
        @Override
        public Key engineGetKey(String alias, char[] password) {
            boolean isFalse = falseKeyAnswers.contains(++keyLookups);
            return isFalse || !pairs.containsKey(alias) ? null : pairs.get(alias).getPrivate();
        }

        @Override
        public Certificate engineGetCertificate(String alias) {
            boolean isFalse = falseCertificateAnswers.contains(++certificateLookups);
            return isFalse || hasNoCertificates || !pairs.containsKey(alias)
                    ? null
                    : new PublicKeyCertificate(pairs.get(alias).getPublic());
        }

        @Override
        public void engineDeleteEntry(String alias) {
            pairs.remove(alias);
            deleted++;
        }

        @Override
        public boolean engineContainsAlias(String alias) {
            return pairs.containsKey(alias);
        }

        @Override
        public void engineLoad(InputStream stream, char[] password) {}

        @Override
        public Certificate[] engineGetCertificateChain(String alias) {
            throw new UnsupportedOperationException();
        }

        @Override
        public Date engineGetCreationDate(String alias) {
            throw new UnsupportedOperationException();
        }

        @Override
        public void engineSetKeyEntry(String alias, Key key, char[] password, Certificate[] chain) {
            throw new UnsupportedOperationException();
        }

        @Override
        public void engineSetKeyEntry(String alias, byte[] key, Certificate[] chain) {
            throw new UnsupportedOperationException();
        }

        @Override
        public void engineSetCertificateEntry(String alias, Certificate certificate) {
            throw new UnsupportedOperationException();
        }

        @Override
        public Enumeration<String> engineAliases() {
            return Collections.enumeration(pairs.keySet());
        }

        @Override
        public int engineSize() {
            return pairs.size();
        }

        @Override
        public boolean engineIsKeyEntry(String alias) {
            return pairs.containsKey(alias);
        }

        @Override
        public boolean engineIsCertificateEntry(String alias) {
            return false;
        }

        @Override
        public String engineGetCertificateAlias(Certificate certificate) {
            throw new UnsupportedOperationException();
        }

        @Override
        public void engineStore(OutputStream stream, char[] password) {
            throw new UnsupportedOperationException();
        }
    }

    public static final class Oaep extends CipherSpi {
        private final Cipher rsa;

        public Oaep() throws GeneralSecurityException {
            rsa = Cipher.getInstance("RSA/ECB/OAEPPadding", "SunJCE");
        }

        @Override
        protected void engineInit(int mode, Key key, AlgorithmParameterSpec spec, SecureRandom random)
                throws InvalidKeyException, InvalidAlgorithmParameterException {
            rsa.init(mode, key, spec);
        }

        @Override
        protected byte[] engineWrap(Key key) throws InvalidKeyException {
            try {
                return rsa.wrap(key);
            } catch (GeneralSecurityException e) {
                throw new InvalidKeyException(e);
            }
        }

        @Override
        protected Key engineUnwrap(byte[] wrapped, String algorithm, int type)
                throws InvalidKeyException, NoSuchAlgorithmException {
            if (failingUnwraps > 0) {
                failingUnwraps--;
                throw new InvalidKeyException("Keystore is busy");
            }
            return rsa.unwrap(wrapped, algorithm, type);
        }

        @Override
        protected void engineSetMode(String mode) {}

        @Override
        protected void engineSetPadding(String padding) {}

        @Override
        protected int engineGetBlockSize() {
            return rsa.getBlockSize();
        }

        @Override
        protected int engineGetOutputSize(int length) {
            return rsa.getOutputSize(length);
        }

        @Override
        protected byte[] engineGetIV() {
            return null;
        }

        @Override
        protected AlgorithmParameters engineGetParameters() {
            return rsa.getParameters();
        }

        @Override
        protected void engineInit(int mode, Key key, SecureRandom random) {
            throw new UnsupportedOperationException();
        }

        @Override
        protected void engineInit(int mode, Key key, AlgorithmParameters parameters, SecureRandom random) {
            throw new UnsupportedOperationException();
        }

        @Override
        protected byte[] engineUpdate(byte[] input, int offset, int length) {
            throw new UnsupportedOperationException();
        }

        @Override
        protected int engineUpdate(byte[] input, int offset, int length, byte[] output, int at) {
            throw new UnsupportedOperationException();
        }

        @Override
        protected byte[] engineDoFinal(byte[] input, int offset, int length) {
            throw new UnsupportedOperationException();
        }

        @Override
        protected int engineDoFinal(byte[] input, int offset, int length, byte[] output, int at) {
            throw new UnsupportedOperationException();
        }
    }
}
