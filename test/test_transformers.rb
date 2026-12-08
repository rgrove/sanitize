# frozen_string_literal: true

require_relative "common"

describe "Transformers" do
  make_my_diffs_pretty!
  parallelize_me!

  # Like `Sanitize.fragment`, but fails the test instead of hanging if Sanitize
  # gets stuck in an infinite loop. Sanitize calls transformers for every node
  # it visits, so a loop calls them far more times than a small input needs.
  def fragment_without_hanging(html, config)
    calls = 0

    count_calls = lambda do |env|
      calls += 1
      flunk "Sanitize is probably stuck in an infinite loop" if calls > 1_000
    end

    Sanitize.fragment(html, config.merge(transformers: [count_calls, *config[:transformers]]))
  end

  it "should receive a complete env Hash as input" do
    Sanitize.fragment("<SPAN>foo</SPAN>",
      foo: :bar,
      transformers: lambda { |env|
        return unless env[:node].element?

        _(env[:config][:foo]).must_equal :bar
        _(env[:is_allowlisted]).must_equal false
        _(env[:is_whitelisted]).must_equal env[:is_allowlisted]
        _(env[:node]).must_be_kind_of Nokogiri::XML::Node
        _(env[:node_name]).must_equal "span"
        _(env[:node_allowlist]).must_be_kind_of Set
        _(env[:node_allowlist]).must_be_empty
        _(env[:node_whitelist]).must_equal env[:node_allowlist]
      })
  end

  it "should traverse all node types, including the fragment itself" do
    nodes = []

    Sanitize.fragment("<div>foo</div><!--bar--><script>cdata!</script>",
      transformers: proc { |env| nodes << env[:node_name] })

    _(nodes).must_equal %w[
      #document-fragment div text text text comment script
    ]
  end

  it "should not traverse the contents of an element whose contents are removed" do
    nodes = []

    Sanitize.fragment("<b><i>foo</i></b><span>bar</span>",
      elements: %w[span],
      remove_contents: %w[b],
      transformers: proc { |env| nodes << env[:node_name] })

    _(nodes).must_equal %w[#document-fragment b span text]
  end

  it "should sanitize the contents of a node that was removed by a transformer" do
    removed = []

    Sanitize.fragment("<p>body</p><aside><b>note</b><img src=x onerror=alert(1)></aside>",
      elements: %w[aside b p],
      transformers: proc { |env|
        if env[:node_name] == "aside"
          removed << env[:node]
          env[:node].unlink
        end
      })

    _(removed.map(&:to_html)).must_equal ["<aside><b>note</b></aside>"]
  end

  it "should sanitize the contents of a removed element whose previous sibling was moved after it by a transformer" do
    transformer = lambda do |env|
      node = env[:node]
      node.add_next_sibling(node.previous_sibling) if node.name == "div" && node.previous_sibling&.name == "p"
    end

    _(Sanitize.fragment(%(<p>a</p><div><b onclick="alert(1)">x</b><script>alert(1)</script></div><i>y</i>),
      Sanitize::Config.merge(Sanitize::Config::BASIC, transformers: transformer)))
      .must_equal " <b>x</b> <p>a</p><i>y</i>"
  end

  it "should sanitize the siblings of a removed element that a transformer moved past them" do
    transformer = lambda do |env|
      node = env[:node]
      node.parent.add_child(node) if node.name == "x" && node.next_sibling
    end

    _(Sanitize.fragment(%(<div><x>k</x><img src="x" onerror="alert(1)"><b onclick="alert(2)">b</b></div>),
      elements: %w[b div img],
      attributes: {"img" => ["src"]},
      transformers: transformer))
      .must_equal %(<div><img src="x"><b>b</b>k</div>)
  end

  it "should sanitize the contents and siblings of a removed element whose previous sibling was moved to a different parent by a transformer" do
    transformer = lambda do |env|
      node = env[:node]
      node.parent.next_sibling.prepend_child(node.previous_sibling) if node.name == "x" && node.previous_sibling&.name == "b"
    end

    _(fragment_without_hanging(%(<div><b>k</b><x><img src="x" onerror="alert(1)"></x><i onclick="alert(2)">z</i></div><p><u>q</u></p>),
      elements: %w[b div i img p u],
      attributes: {"img" => ["src"]},
      transformers: transformer))
      .must_equal %(<div><img src="x"><i>z</i></div><p><b>k</b><u>q</u></p>)
  end

  it "should sanitize the siblings of an element that a transformer unlinked after moving its previous sibling to a different parent" do
    transformer = lambda do |env|
      node = env[:node]

      if node.name == "x"
        node.parent.next_sibling.prepend_child(node.previous_sibling) if node.previous_sibling&.name == "b"
        node.unlink
      end
    end

    _(fragment_without_hanging(%(<div><b>k</b><x>x</x><i onclick="alert(1)">z</i></div><p><u>q</u></p>),
      elements: %w[b div i p u],
      transformers: transformer))
      .must_equal %(<div><i>z</i></div><p><b>k</b><u>q</u></p>)
  end

  it "should sanitize the contents of a removed element that was moved to a different parent by a transformer" do
    transformer = lambda do |env|
      node = env[:node]
      previous_sibling = node.previous_sibling
      previous_sibling << node if node.name == "x" && previous_sibling&.name == "div"
    end

    _(Sanitize.fragment(%(<div>a</div><x><img src="x" onerror="alert(1)"></x><i>z</i>),
      elements: %w[div i img],
      attributes: {"img" => ["src"]},
      transformers: transformer))
      .must_equal %(<div>a<img src="x"></div><i>z</i>)
  end

  # https://github.com/rgrove/sanitize/issues/255
  it "should not loop forever when a transformer adds an element to text in a removed text content element" do
    linkify = lambda do |env|
      node = env[:node]
      return unless node.text?
      return if node.ancestors.any? { |a| a.name == "a" }

      url = node.text[%r{https?://\S+}]
      return unless url

      before, after = node.text.split(url, 2)
      link = Nokogiri::XML::Node.new("a", node.document)
      link["href"] = url
      link.content = url
      node.content = before
      node.add_next_sibling(link)
      link.add_next_sibling(Nokogiri::XML::Text.new(after.to_s, node.document))
    end

    config = {
      elements: %w[a],
      attributes: {"a" => ["href"]},
      remove_contents: %w[script style textarea],
      transformers: linkify
    }

    _(fragment_without_hanging("<style>https://example.com</style>", config)).must_equal ""
    _(fragment_without_hanging("<script>https://example.com</script>", config)).must_equal ""
    _(fragment_without_hanging("<textarea>https://example.com</textarea>", config)).must_equal ""

    _(fragment_without_hanging("<p>https://example.com</p>", config))
      .must_equal ' <a href="https://example.com">https://example.com</a> '

    # Allowlisted elements that Sanitize removes anyway: `<noscript>` is always
    # removed, and `<style>` is removed when its sanitized CSS is empty.
    config = config.merge(elements: %w[a noscript style], remove_contents: false)

    _(fragment_without_hanging("<noscript>https://example.com</noscript>", config)).must_equal ""
    _(fragment_without_hanging("<style>https://example.com</style>", config)).must_equal ""
  end

  it "should perform top-down traversal" do
    nodes = []

    Sanitize.fragment("<div><span><strong>foo</strong></span><b></b></div><p>bar</p>",
      transformers: proc { |env| nodes << env[:node_name] if env[:node].element? })

    _(nodes).must_equal %w[div span strong b p]
  end

  it "should allowlist nodes in the node allowlist" do
    _(Sanitize.fragment('<div class="foo">foo</div><span>bar</span>',
      transformers: [
        proc { |env|
          {node_allowlist: [env[:node]]} if env[:node_name] == "div"
        },

        proc { |env|
          _(env[:is_allowlisted]).must_equal false unless env[:node_name] == "div"
          _(env[:is_allowlisted]).must_equal true if env[:node_name] == "div"
          _(env[:node_allowlist]).must_include env[:node] if env[:node_name] == "div"
          _(env[:is_whitelisted]).must_equal env[:is_allowlisted]
          _(env[:node_whitelist]).must_equal env[:node_allowlist]
        }
      ])).must_equal '<div class="foo">foo</div>bar'
  end

  it "should clear the node allowlist after each fragment" do
    called = false

    Sanitize.fragment("<div>foo</div>",
      transformers: proc { |env| {node_allowlist: [env[:node]]} })

    Sanitize.fragment("<div>foo</div>",
      transformers: proc { |env|
        called = true
        _(env[:is_allowlisted]).must_equal false
        _(env[:is_whitelisted]).must_equal env[:is_allowlisted]
        _(env[:node_allowlist]).must_be_empty
        _(env[:node_whitelist]).must_equal env[:node_allowlist]
      })

    _(called).must_equal true
  end

  it "should accept a method transformer" do
    def transformer(env)
    end
    _(Sanitize.fragment("<div>foo</div>", transformers: method(:transformer)))
      .must_equal(" foo ")
  end

  describe "Image allowlist transformer" do
    require "uri"

    image_allowlist_transformer = lambda do |env|
      # Ignore everything except <img> elements.
      return unless env[:node_name] == "img"

      node = env[:node]
      image_uri = URI.parse(node["src"])

      # Only allow relative URLs or URLs with the example.com domain. The
      # image_uri.host.nil? check ensures that protocol-relative URLs like
      # "//evil.com/foo.jpg" are not allowed.
      unless image_uri.host == "example.com"
        unless image_uri.host.nil? && image_uri.relative?
          node.unlink # `Nokogiri::XML::Node#unlink` removes a node from the document
        end
      end
    end

    before do
      @s = Sanitize.new(Sanitize::Config.merge(Sanitize::Config::RELAXED,
        transformers: image_allowlist_transformer))
    end

    it "should allow images with relative URLs" do
      input = '<img src="/foo/bar.jpg">'
      _(@s.fragment(input)).must_equal(input)
    end

    it "should allow images at the example.com domain" do
      input = '<img src="http://example.com/foo/bar.jpg">'
      _(@s.fragment(input)).must_equal(input)

      input = '<img src="https://example.com/foo/bar.jpg">'
      _(@s.fragment(input)).must_equal(input)

      input = '<img src="//example.com/foo/bar.jpg">'
      _(@s.fragment(input)).must_equal(input)
    end

    it "should not allow images at other domains" do
      input = '<img src="http://evil.com/foo/bar.jpg">'
      _(@s.fragment(input)).must_equal("")

      input = '<img src="https://evil.com/foo/bar.jpg">'
      _(@s.fragment(input)).must_equal("")

      input = '<img src="//evil.com/foo/bar.jpg">'
      _(@s.fragment(input)).must_equal("")

      input = '<img src="http://subdomain.example.com/foo/bar.jpg">'
      _(@s.fragment(input)).must_equal("")
    end
  end

  describe "YouTube transformer" do
    youtube_transformer = lambda do |env|
      node = env[:node]
      node_name = env[:node_name]

      # Don't continue if this node is already allowlisted or is not an element.
      return if env[:is_allowlisted] || !node.element?

      # Don't continue unless the node is an iframe.
      return unless node_name == "iframe"

      # Verify that the video URL is actually a valid YouTube video URL.
      return unless %r{\A(?:https?:)?//(?:www\.)?youtube(?:-nocookie)?\.com/}.match?(node["src"])

      # We're now certain that this is a YouTube embed, but we still need to run
      # it through a special Sanitize step to ensure that no unwanted elements or
      # attributes that don't belong in a YouTube embed can sneak in.
      Sanitize.node!(node, {
        elements: %w[iframe],

        attributes: {
          "iframe" => %w[allowfullscreen frameborder height src width]
        }
      })

      # Now that we're sure that this is a valid YouTube embed and that there are
      # no unwanted elements or attributes hidden inside it, we can tell Sanitize
      # to allowlist the current node.
      {node_allowlist: [node]}
    end

    it "should allow HTTP YouTube video embeds" do
      input = '<iframe width="420" height="315" src="http://www.youtube.com/embed/QH2-TGUlwu4" frameborder="0" allowfullscreen bogus="bogus"><script>alert()</script></iframe>'

      _(Sanitize.fragment(input, transformers: youtube_transformer))
        .must_equal '<iframe width="420" height="315" src="http://www.youtube.com/embed/QH2-TGUlwu4" frameborder="0" allowfullscreen=""></iframe>'
    end

    it "should allow HTTPS YouTube video embeds" do
      input = '<iframe width="420" height="315" src="https://www.youtube.com/embed/QH2-TGUlwu4" frameborder="0" allowfullscreen bogus="bogus"><script>alert()</script></iframe>'

      _(Sanitize.fragment(input, transformers: youtube_transformer))
        .must_equal '<iframe width="420" height="315" src="https://www.youtube.com/embed/QH2-TGUlwu4" frameborder="0" allowfullscreen=""></iframe>'
    end

    it "should allow protocol-relative YouTube video embeds" do
      input = '<iframe width="420" height="315" src="//www.youtube.com/embed/QH2-TGUlwu4" frameborder="0" allowfullscreen bogus="bogus"><script>alert()</script></iframe>'

      _(Sanitize.fragment(input, transformers: youtube_transformer))
        .must_equal '<iframe width="420" height="315" src="//www.youtube.com/embed/QH2-TGUlwu4" frameborder="0" allowfullscreen=""></iframe>'
    end

    it "should allow privacy-enhanced YouTube video embeds" do
      input = '<iframe width="420" height="315" src="https://www.youtube-nocookie.com/embed/QH2-TGUlwu4" frameborder="0" allowfullscreen bogus="bogus"><script>alert()</script></iframe>'

      _(Sanitize.fragment(input, transformers: youtube_transformer))
        .must_equal '<iframe width="420" height="315" src="https://www.youtube-nocookie.com/embed/QH2-TGUlwu4" frameborder="0" allowfullscreen=""></iframe>'
    end

    it "should not allow non-YouTube video embeds" do
      input = '<iframe width="420" height="315" src="http://www.fake-youtube.com/embed/QH2-TGUlwu4" frameborder="0" allowfullscreen></iframe>'

      _(Sanitize.fragment(input, transformers: youtube_transformer))
        .must_equal("")
    end
  end

  describe "DOM modification transformer" do
    b_to_strong_tag_transformer = lambda do |env|
      node = env[:node]
      node_name = env[:node_name]

      if node_name == "b"
        node.name = "strong"
      end
    end

    it "should allow the <b> tag to be changed to a <strong> tag" do
      input = "<b>text</b>"

      _(Sanitize.fragment(input, elements: ["strong"], transformers: b_to_strong_tag_transformer))
        .must_equal "<strong>text</strong>"
    end
  end

  # https://github.com/rgrove/sanitize/issues/255
  describe "Linkify transformer" do
    # Elements that can contain links. Since Sanitize sanitizes a text node's
    # ancestors before the text node itself, a text node's parent is final by
    # the time the transformer sees it.
    linkable_parents = Set["#document-fragment", "b", "p"]

    # If this transformer added a link that Sanitize then removed, the link's
    # text would be left behind and linked again, forever. So it only adds
    # links when they're allowed where they're added.
    linkify_transformer = lambda do |env|
      node = env[:node]
      return unless node.text?
      return unless env[:config][:elements].include?("a")
      return unless linkable_parents.include?(node.parent&.name)
      return if node.ancestors.any? { |a| a.name == "a" }

      url = node.text[%r{https?://\S+}]
      return unless url

      before, after = node.text.split(url, 2)
      link = Nokogiri::XML::Node.new("a", node.document)
      link["href"] = url
      link.content = url
      node.content = before
      node.add_next_sibling(link)
      link.add_next_sibling(Nokogiri::XML::Text.new(after.to_s, node.document))
    end

    config = {
      elements: %w[a b p],
      attributes: {"a" => ["href"]},
      transformers: linkify_transformer
    }

    it "should turn URLs into links" do
      _(fragment_without_hanging("see https://example.com/ and <b>http://example.net/</b>", config))
        .must_equal 'see <a href="https://example.com/">https://example.com/</a> and <b><a href="http://example.net/">http://example.net/</a></b>'

      _(fragment_without_hanging("<p>https://example.com/ https://example.net/</p>", config))
        .must_equal '<p><a href="https://example.com/">https://example.com/</a> <a href="https://example.net/">https://example.net/</a></p>'

      # The `<span>` is removed before its text is linked.
      _(fragment_without_hanging("<span>https://example.com/</span>", config))
        .must_equal '<a href="https://example.com/">https://example.com/</a>'
    end

    it "should not link URLs that are already inside links" do
      input = '<a href="https://example.com/"><b>https://example.com/</b></a>'
      _(fragment_without_hanging(input, config)).must_equal input
    end

    it "should not link URLs where links aren't allowed" do
      relaxed_config = Sanitize::Config.merge(Sanitize::Config::RELAXED,
        elements: Sanitize::Config::RELAXED[:elements] + %w[option select textarea],
        transformers: linkify_transformer)

      [
        "<select><option>https://example.com/</option></select>",
        "<style>a{background:url(https://example.com/x.png)}</style>",
        "<textarea>https://example.com/</textarea>",
        "<title>https://example.com/</title>"
      ].each do |input|
        _(fragment_without_hanging(input, relaxed_config)).must_equal input
      end

      _(fragment_without_hanging("<p>https://example.com/</p>", config.merge(elements: %w[b p])))
        .must_equal "<p>https://example.com/</p>"
    end
  end
end
