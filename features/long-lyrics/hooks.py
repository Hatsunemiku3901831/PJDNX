def observers(main_text, ctx):
    from pjdios import lyric_hooks

    lyric_hooks.verify_lyrics(main_text)
    return lyric_hooks.sites()
