package android.security.keystore;

import java.math.BigInteger;
import java.security.spec.AlgorithmParameterSpec;
import java.util.Date;
import javax.security.auth.x500.X500Principal;

public final class KeyGenParameterSpec implements AlgorithmParameterSpec {
    private final String alias;

    private KeyGenParameterSpec(String alias) {
        this.alias = alias;
    }

    public String getKeystoreAlias() {
        return alias;
    }

    public static final class Builder {
        private final String alias;

        public Builder(String alias, int purposes) {
            this.alias = alias;
        }

        public Builder setCertificateSubject(X500Principal subject) {
            return this;
        }

        public Builder setDigests(String... digests) {
            return this;
        }

        public Builder setBlockModes(String... modes) {
            return this;
        }

        public Builder setEncryptionPaddings(String... paddings) {
            return this;
        }

        public Builder setCertificateSerialNumber(BigInteger number) {
            return this;
        }

        public Builder setCertificateNotBefore(Date date) {
            return this;
        }

        public Builder setCertificateNotAfter(Date date) {
            return this;
        }

        public KeyGenParameterSpec build() {
            return new KeyGenParameterSpec(alias);
        }
    }
}
