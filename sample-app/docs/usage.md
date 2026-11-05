# Using wordtools

    from wordtools.text import slugify, word_count

    slugify("Hello, World!")      # "hello-world"
    word_count("a b  c")          # 3

The command line reads stdin and prints `lines`, `words` and `slug`.
