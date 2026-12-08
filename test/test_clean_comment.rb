# frozen_string_literal: true

require_relative "common"

describe "Sanitize::Transformers::CleanComment" do
  make_my_diffs_pretty!
  parallelize_me!

  describe "when :allow_comments is false" do
    before do
      @s = Sanitize.new(allow_comments: false, elements: ["div"])
    end

    it "should remove comments" do
      _(@s.fragment("foo <!-- comment --> bar")).must_equal "foo  bar"
      _(@s.fragment("foo <!-- ")).must_equal "foo "
      _(@s.fragment("foo <!-- - -> bar")).must_equal "foo "
      _(@s.fragment("foo <!--\n\n\n\n-->bar")).must_equal "foo bar"
      _(@s.fragment("foo <!-- <!-- <!-- --> --> -->bar")).must_equal "foo  --&gt; --&gt;bar"
      _(@s.fragment("foo <div <!-- comment -->>bar</div>")).must_equal "foo <div>&gt;bar</div>"

      # Special case: the comment markup is inside a <script>, which makes it
      # text content and not an actual HTML comment.
      _(@s.fragment("<script><!-- comment --></script>")).must_equal ""

      _(Sanitize.fragment("<script><!-- comment --></script>", allow_comments: false, elements: ["script"]))
        .must_equal "<script><!-- comment --></script>"
    end
  end

  describe "when :allow_comments is true" do
    before do
      @s = Sanitize.new(allow_comments: true, elements: ["div"])
    end

    it "should allow comments" do
      _(@s.fragment("foo <!-- comment --> bar")).must_equal "foo <!-- comment --> bar"
      _(@s.fragment("foo <!-- ")).must_equal "foo <!-- -->"
      _(@s.fragment("foo <!-- - -> bar")).must_equal "foo <!-- - -> bar-->"
      _(@s.fragment("foo <!--\n\n\n\n-->bar")).must_equal "foo <!--\n\n\n\n-->bar"
      _(@s.fragment("foo <!-- <!-- <!-- --> --> -->bar")).must_equal "foo <!-- <!-- <!-- --> --&gt; --&gt;bar"
      _(@s.fragment("foo <div <!-- comment -->>bar</div>")).must_equal "foo <div>&gt;bar</div>"

      _(Sanitize.fragment("<script><!-- comment --></script>", allow_comments: true, elements: ["script"]))
        .must_equal "<script><!-- comment --></script>"
    end

    it "should remove comments inside text content elements in a foreign namespace" do
      s = Sanitize.new(allow_comments: true, elements: %w[a math svg textarea], remove_contents: false)

      _(s.fragment("<svg><textarea><!-- comment --></textarea></svg>")).must_equal "<svg><textarea></textarea></svg>"
      _(s.fragment("<math><textarea><a><!-- comment --></a></textarea></math>")).must_equal "<math><textarea></textarea></math>"
    end

    it "should remove allowlisted comments inside text content elements in a foreign namespace" do
      s = Sanitize.new(
        allow_comments: true,
        elements: %w[svg textarea],
        remove_contents: false,
        transformers: ->(env) { {node_allowlist: [env[:node]]} if env[:node].comment? }
      )

      _(s.fragment("<svg><textarea><!-- comment --></textarea></svg>")).must_equal "<svg><textarea></textarea></svg>"
    end

    # An HTML parser never produces a comment like this, but one can be created
    # programmatically before a node is passed to `Sanitize#node!`.
    it "should remove comments that would end early when serialized" do
      ["--><img src=x onerror=alert(1)>", "--!><img>", "><img>", "-><img>", "a-->b"].each do |content|
        frag = Nokogiri::HTML5.fragment("<div></div>")
        frag.at_css("div") << Nokogiri::XML::Comment.new(frag.document, content)
        @s.node!(frag)

        _(frag.to_html).must_equal("<div></div>", "content: #{content.inspect}")
      end
    end

    it "should remove allowlisted comments that would end early when serialized" do
      s = Sanitize.new(
        elements: ["div"],
        transformers: ->(env) { {node_allowlist: [env[:node]]} if env[:node].comment? }
      )

      frag = Nokogiri::HTML5.fragment("<div></div>")
      frag.at_css("div") << Nokogiri::XML::Comment.new(frag.document, "--><img src=x onerror=alert(1)>")
      s.node!(frag)

      _(frag.to_html).must_equal "<div></div>"
    end

    it "should keep programmatically created comments that wouldn't end early when serialized" do
      ["-", "--", "a-", "a--", "a--!", "x->", "<!-", "a->b"].each do |content|
        frag = Nokogiri::HTML5.fragment("<div></div>")
        frag.at_css("div") << Nokogiri::XML::Comment.new(frag.document, content)
        @s.node!(frag)

        _(frag.to_html).must_equal("<div><!--#{content}--></div>", "content: #{content.inspect}")
      end
    end

    it "should empty a comment that would end early when serialized if it doesn't have a parent" do
      comment = Nokogiri::XML::Comment.new(Nokogiri::HTML5::Document.new, "--><img src=x onerror=alert(1)>")
      @s.node!(comment)

      _(comment.to_html).must_equal "<!---->"
    end
  end
end
