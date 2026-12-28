def host_sources(mod, ctx):
    from pjdios import ios_keys
    if ctx["ios"]:
        return {"dm/ios/Sources/PJDKeyMap.h": ios_keys.keymap()}
    return {"dm/host/PJDMacKeyMap.h": ios_keys.mac_keymap()}


def check(app, ctx):
    from pjdios import ios_keys
    from pjdios.common import digest, require

    sha = digest(ios_keys.TABLE)
    require(sha.encode() in ctx["executable"], "stale keyboard.tsv, rebuild the app")
    ctx["proof"]["keyboard"] = sha
