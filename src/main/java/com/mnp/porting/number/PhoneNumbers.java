package com.mnp.porting.number;

import java.util.regex.Pattern;

/** Phone number format rule: exactly 11 digits, as text (they start with 0). */
public final class PhoneNumbers {

    private static final Pattern FORMAT = Pattern.compile("^[0-9]{11}$");

    private PhoneNumbers() {
    }

    public static boolean isValidFormat(String value) {
        return value != null && FORMAT.matcher(value).matches();
    }
}
