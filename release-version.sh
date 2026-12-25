# Shared by the release scripts. Treat the configuration as data.
nook_read_version() {
    NOOK_VERSION="$(awk -F ' = ' '$1 == "MARKETING_VERSION" { print $2 }' Version.xcconfig)"
    NOOK_BUILD="$(awk -F ' = ' '$1 == "CURRENT_PROJECT_VERSION" { print $2 }' Version.xcconfig)"
    if ! [[ "$NOOK_VERSION" =~ '^[0-9]+\.[0-9]+\.[0-9]+$' && "$NOOK_BUILD" =~ '^[1-9][0-9]*$' ]]; then
        print -u2 'Version.xcconfig contains an invalid or duplicate version.'
        return 1
    fi
}
