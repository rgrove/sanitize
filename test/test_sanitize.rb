# frozen_string_literal: true

require_relative "common"

describe "Sanitize" do
  describe "initializer" do
    it "should not modify a transformers array in the given config" do
      transformers = [
        lambda {}
      ]

      Sanitize.new({transformers: transformers})
      _(transformers.length).must_equal(1)
    end
  end

  describe "instance methods" do
    before do
      @s = Sanitize.new
    end

    describe "#document" do
      before do
        @s = Sanitize.new(elements: ["html"])
      end

      it "should sanitize an HTML document" do
        _(@s.document('<!doctype html><html><b>Lo<!-- comment -->rem</b> <a href="pants" title="foo">ipsum</a> <a href="http://foo.com/"><strong>dolor</strong></a> sit<br/>amet <script>alert("hello world");</script></html>'))
          .must_equal "<html>Lorem ipsum dolor sit amet </html>"
      end

      it "should not modify the input string" do
        input = "<!DOCTYPE html><b>foo</b>"
        @s.document(input)
        _(input).must_equal("<!DOCTYPE html><b>foo</b>")
      end

      it "should not choke on frozen documents" do
        _(@s.document("<!doctype html><html><b>foo</b>")).must_equal "<html>foo</html>"
      end

      it "should normalize newlines" do
        _(@s.document("a\r\n\n\r\r\r\nz")).must_equal "<html>a\n\n\n\n\nz</html>"
      end

      it "should strip control characters (except ASCII whitespace)" do
        sample_control_chars = "\u0001\u0008\u000b\u000e\u001f\u007f\u009f"
        whitespace = "\t\n\f\u0020"
        _(@s.document("a#{sample_control_chars}#{whitespace}z")).must_equal "<html>a#{whitespace}z</html>"
      end

      it "should strip non-characters" do
        sample_non_chars = "\ufdd0\ufdef\ufffe\uffff\u{1fffe}\u{1ffff}\u{2fffe}\u{2ffff}\u{3fffe}\u{3ffff}\u{4fffe}\u{4ffff}\u{5fffe}\u{5ffff}\u{6fffe}\u{6ffff}\u{7fffe}\u{7ffff}\u{8fffe}\u{8ffff}\u{9fffe}\u{9ffff}\u{afffe}\u{affff}\u{bfffe}\u{bffff}\u{cfffe}\u{cffff}\u{dfffe}\u{dffff}\u{efffe}\u{effff}\u{ffffe}\u{fffff}\u{10fffe}\u{10ffff}"
        _(@s.document("a#{sample_non_chars}z")).must_equal "<html>az</html>"
      end

      it "should replace invalid UTF-8 byte sequences" do
        invalid_utf8 = "a\xFFb".b.force_encoding(Encoding::UTF_8)
        _(@s.document(invalid_utf8)).must_equal "<html>a\uFFFDb</html>"
        _(invalid_utf8.bytes).must_equal [97, 255, 98]

        frozen_invalid_utf8 = "a\xC3\x28\x01b".b.force_encoding(Encoding::UTF_8).freeze
        _(@s.document(frozen_invalid_utf8)).must_equal "<html>a\uFFFD(b</html>"
      end

      describe "when html body exceeds Nokogiri::Gumbo::DEFAULT_MAX_TREE_DEPTH" do
        let(:content) do
          content = nest_html_content("<b>foo</b>", Nokogiri::Gumbo::DEFAULT_MAX_TREE_DEPTH)
          "<html>#{content}</html>"
        end

        it "raises an ArgumentError exception" do
          assert_raises ArgumentError do
            @s.document(content)
          end
        end

        describe "and :max_tree_depth of -1 is supplied in :parser_options" do
          before do
            @s = Sanitize.new(elements: ["html"], parser_options: {max_tree_depth: -1})
          end

          it "does not raise an ArgumentError exception" do
            _(@s.document(content)).must_equal "<html>foo</html>"
          end
        end
      end
    end

    describe "#fragment" do
      it "should sanitize an HTML fragment" do
        _(@s.fragment('<b>Lo<!-- comment -->rem</b> <a href="pants" title="foo">ipsum</a> <a href="http://foo.com/"><strong>dolor</strong></a> sit<br/>amet <script>alert("hello world");</script>'))
          .must_equal "Lorem ipsum dolor sit amet "
      end

      it "should not modify the input string" do
        input = "<b>foo</b>"
        @s.fragment(input)
        _(input).must_equal "<b>foo</b>"
      end

      it "should not choke on fragments containing <html> or <body>" do
        _(@s.fragment("<html><b>foo</b></html>")).must_equal "foo"
        _(@s.fragment("<body><b>foo</b></body>")).must_equal "foo"
        _(@s.fragment("<html><body><b>foo</b></body></html>")).must_equal "foo"
        _(@s.fragment("<!DOCTYPE html><html><body><b>foo</b></body></html>")).must_equal "foo"
      end

      it "should not choke on frozen fragments" do
        _(@s.fragment("<b>foo</b>")).must_equal "foo"
      end

      it "should normalize newlines" do
        _(@s.fragment("a\r\n\n\r\r\r\nz")).must_equal "a\n\n\n\n\nz"
      end

      it "should strip control characters (except ASCII whitespace)" do
        sample_control_chars = "\u0001\u0008\u000b\u000e\u001f\u007f\u009f"
        whitespace = "\t\n\f\u0020"
        _(@s.fragment("a#{sample_control_chars}#{whitespace}z")).must_equal "a#{whitespace}z"
      end

      it "should strip non-characters" do
        sample_non_chars = "\ufdd0\ufdef\ufffe\uffff\u{1fffe}\u{1ffff}\u{2fffe}\u{2ffff}\u{3fffe}\u{3ffff}\u{4fffe}\u{4ffff}\u{5fffe}\u{5ffff}\u{6fffe}\u{6ffff}\u{7fffe}\u{7ffff}\u{8fffe}\u{8ffff}\u{9fffe}\u{9ffff}\u{afffe}\u{affff}\u{bfffe}\u{bffff}\u{cfffe}\u{cffff}\u{dfffe}\u{dffff}\u{efffe}\u{effff}\u{ffffe}\u{fffff}\u{10fffe}\u{10ffff}"
        _(@s.fragment("a#{sample_non_chars}z")).must_equal "az"
      end

      it "should replace invalid UTF-8 byte sequences" do
        invalid_utf8 = "a\xFFb".b.force_encoding(Encoding::UTF_8)
        _(@s.fragment(invalid_utf8)).must_equal "a\uFFFDb"
        _(invalid_utf8.bytes).must_equal [97, 255, 98]

        frozen_invalid_utf8 = "a\xC3\x28\x01b".b.force_encoding(Encoding::UTF_8).freeze
        _(@s.fragment(frozen_invalid_utf8)).must_equal "a\uFFFD(b"

        binary = "a\xFFb".b
        _(@s.fragment(binary)).must_equal "a\uFFFDb"
      end

      describe "when html body exceeds Nokogiri::Gumbo::DEFAULT_MAX_TREE_DEPTH" do
        let(:content) do
          content = nest_html_content("<b>foo</b>", Nokogiri::Gumbo::DEFAULT_MAX_TREE_DEPTH)
          "<body>#{content}</body>"
        end

        it "raises an ArgumentError exception" do
          assert_raises ArgumentError do
            @s.fragment(content)
          end
        end

        describe "and :max_tree_depth of -1 is supplied in :parser_options" do
          before do
            @s = Sanitize.new(parser_options: {max_tree_depth: -1})
          end

          it "does not raise an ArgumentError exception" do
            _(@s.fragment(content)).must_equal "foo"
          end
        end
      end
    end

    describe "#node!" do
      it "should sanitize a Nokogiri::XML::Node" do
        doc = Nokogiri::HTML5.parse('<b>Lo<!-- comment -->rem</b> <a href="pants" title="foo">ipsum</a> <a href="http://foo.com/"><strong>dolor</strong></a> sit<br/>amet <script>alert("hello world");</script>')
        frag = doc.fragment

        doc.xpath("/html/body/node()").each { |node| frag << node }

        @s.node!(frag)
        _(frag.to_html).must_equal "Lorem ipsum dolor sit amet "
      end

      describe "when the given node is an allowlisted element with a parent" do
        before do
          @s = Sanitize.new(Sanitize::Config::BASIC)
        end

        it "should sanitize the element and its descendants" do
          frag = Nokogiri::HTML5.fragment(%[<p title="x"><b onclick="alert(1)">foo</b><script>alert(1)</script></p>])
          node = frag.at_css("p")

          _(@s.node!(node)).must_be_same_as(node)
          _(frag.to_html).must_equal "<p><b>foo</b></p>"
        end

        it "should not sanitize the element's siblings" do
          frag = Nokogiri::HTML5.fragment(%(<i onclick="a">x</i><p>foo</p><i onclick="b">y</i>))
          @s.node!(frag.at_css("p"))

          _(frag.to_html).must_equal %(<i onclick="a">x</i><p>foo</p><i onclick="b">y</i>)
        end
      end

      describe "when the given node is a non-allowlisted element with a parent" do
        before do
          @s = Sanitize.new(Sanitize::Config::BASIC)
        end

        it "should sanitize the element's descendants after moving them into its parent" do
          frag = Nokogiri::HTML5.fragment(%[<div id="host"><form onmouseover="alert(1)"><img src="x" onerror="alert(1)"><a href="javascript:alert(1)" onclick="alert(1)">x</a><script>alert(1)</script><b title="x">y</b></form></div>])
          @s.node!(frag.at_css("form"))

          _(frag.to_html).must_equal %(<div id="host"><a rel="nofollow">x</a><b>y</b></div>)
        end

        it "should return the removed element without its attributes" do
          frag = Nokogiri::HTML5.fragment(%[<div><form id="a" onmouseover="alert(1)">x</form></div>])
          form = frag.at_css("form")

          _(@s.node!(form)).must_be_same_as(form)
          _(form.parent).must_be_nil
          _(form.to_html).must_equal "<form></form>"
        end

        it "should remove the element's contents if configured to" do
          frag = Nokogiri::HTML5.fragment(%[<div>a<script>alert(1)</script>b</div>])
          @s.node!(frag.at_css("script"))

          _(frag.to_html).must_equal "<div>ab</div>"
        end

        it "should sanitize the element's descendants when it's replaced with whitespace" do
          frag = Nokogiri::HTML5.fragment(%[<div>a<p onclick="alert(1)"><b onclick="alert(1)">x</b><img src="x" onerror="alert(1)"></p>b</div>])
          Sanitize.node!(frag.at_css("p"), Sanitize::Config::RESTRICTED)

          _(frag.to_html).must_equal "<div>a <b>x</b> b</div>"
        end

        it "should not sanitize the element's siblings" do
          frag = Nokogiri::HTML5.fragment(%(<i onclick="a">x</i><form><b onclick="c">y</b></form><i onclick="b">z</i>))
          @s.node!(frag.at_css("form"))

          _(frag.to_html).must_equal %(<i onclick="a">x</i><b>y</b><i onclick="b">z</i>)
        end

        it "should sanitize the element's descendants with its own config when called from a transformer" do
          transformer = lambda do |env|
            Sanitize.node!(env[:node], Sanitize::Config::RESTRICTED) if env[:node_name] == "div"
          end

          _(Sanitize.fragment(%(<div><a href="http://example.com/" title="t">x</a><i>y</i></div>), Sanitize::Config.merge(Sanitize::Config::RELAXED, transformers: transformer)))
            .must_equal " x<i>y</i> "
        end

        it "should sanitize the element's descendants when a transformer moves the element's next sibling before it" do
          transformer = lambda do |env|
            node = env[:node]
            node.add_previous_sibling(node.next_sibling) if node.name == "div" && node.next_sibling
          end

          frag = Nokogiri::HTML5.fragment(%(<p>a</p><div><b onclick="alert(1)">x</b><script>alert(1)</script></div><span>y</span>))
          Sanitize.node!(frag.at_css("div"), Sanitize::Config.merge(Sanitize::Config::BASIC, transformers: transformer))

          _(frag.to_html).must_equal "<p>a</p><span>y</span> <b>x</b> "
        end

        it "should not sanitize the element's siblings when a transformer removes the element's previous sibling" do
          transformer = lambda do |env|
            env[:node].previous_sibling&.unlink if env[:node_name] == "div"
          end

          frag = Nokogiri::HTML5.fragment(%(<a href="javascript:x()">a</a><i>b</i><div><b onclick="alert(1)">x</b></div><a href="javascript:y()">c</a>))
          Sanitize.node!(frag.at_css("div"), Sanitize::Config.merge(Sanitize::Config::BASIC, transformers: transformer))

          _(frag.to_html).must_equal %(<a href="javascript:x()">a</a> <b>x</b> <a href="javascript:y()">c</a>)
        end

        it "should sanitize the element's descendants when a transformer replaces the element with them" do
          transformer = lambda do |env|
            node = env[:node]

            if node.name == "div"
              node.add_previous_sibling(node.children)
              node.unlink
            end
          end

          frag = Nokogiri::HTML5.fragment(%(<p>a</p><div><img src="x" onerror="alert(1)"></div><p onclick="x">b</p>))
          Sanitize.node!(frag.at_css("div"), elements: %w[img p], attributes: {"img" => ["src"]}, transformers: transformer)

          _(frag.to_html).must_equal %(<p>a</p><img src="x"><p onclick="x">b</p>)
        end

        it "should sanitize the element's descendants when a transformer moves one of them past the element's next sibling" do
          transformer = lambda do |env|
            node = env[:node]
            node.parent.add_child(node) if node.name == "x" && node.next_sibling
          end

          frag = Nokogiri::HTML5.fragment(%(<div><form><x><img src="x" onerror="alert(1)"></x>a</form><i onclick="x">b</i></div>))
          Sanitize.node!(frag.at_css("form"), elements: %w[div i img], attributes: {"img" => ["src"]}, transformers: transformer)

          _(frag.to_html).must_equal %(<div>a<i onclick="x">b</i><img src="x"></div>)
        end

        it "should remove the contents of an unescaped text parent if the element's text would end it early" do
          frag = Nokogiri::HTML5.fragment("<xmp></xmp>")
          b = frag.document.create_element("b", "</xmp><img src=x onerror=alert(1)>")
          frag.at_css("xmp") << b
          Sanitize.node!(b, Sanitize::Config::RELAXED)

          _(frag.to_html).must_equal "<xmp></xmp>"
        end
      end

      describe "when the given node is a non-allowlisted element without a parent" do
        it "should keep the element but remove its attributes and sanitize its descendants" do
          div = Nokogiri::HTML5.fragment(%[<div id="a" onclick="alert(1)"><b title="x">foo</b><script>alert(1)</script><div>bar</div></div>]).at_css("div")
          div.unlink

          Sanitize.new(Sanitize::Config.merge(Sanitize::Config::BASIC, attributes: {all: ["id"]})).node!(div)
          _(div.to_html).must_equal "<div><b>foo</b> bar </div>"
        end

        it "should remove the element's contents if they'd be removed along with it" do
          div = Nokogiri::HTML5::Document.new.create_element("div", "foo")

          Sanitize.node!(div, remove_contents: ["div"])
          _(div.to_html).must_equal "<div></div>"
        end

        it "should remove the element's contents if they'd be serialized without being escaped" do
          doc = Nokogiri::HTML5::Document.new

          %w[iframe noembed noframes noscript plaintext script style xmp].each do |name|
            element = doc.create_element(name, "<img src=x onerror=alert(1)>")

            Sanitize.node!(element, remove_contents: false)
            _(element.to_html).must_equal "<#{name}></#{name}>"
          end
        end

        # Nokogiri serializes a detached element without its namespace, so
        # browsers would parse it as an HTML element.
        it "should remove the contents of a foreign element that browsers would parse as an unescaped text element" do
          svg = Nokogiri::HTML5.fragment("<svg><script>alert(1)</script><style>a{}</style></svg>").at_css("svg")

          svg.children.each do |element|
            element.unlink
            Sanitize.node!(element, remove_contents: false)
            _(element.to_html).must_equal "<#{element.name}></#{element.name}>"
          end
        end

        it "should sanitize the descendants of a foreign element as if it were an HTML element" do
          {"math" => "mrow", "svg" => "g"}.each do |root, name|
            element = Nokogiri::HTML5.fragment("<#{root}><#{name}><style>a { font-family: x&gt;position:fixed }</style><a href=\"https://example.com/\">foo</a></#{name}></#{root}>").at_css(name)
            element.unlink

            Sanitize.node!(element, Sanitize::Config::RELAXED)
            _(element.to_html).must_equal "<#{name}>foo</#{name}>"
          end
        end

        # Browsers would parse the contents of a `<math>` or `<svg>` element as
        # MathML or SVG, so an HTML `<style>` element in it would be parsed as a
        # MathML or SVG `<style>` element whose text is parsed as markup.
        it "should remove the contents of a <math> or <svg> element" do
          config = Sanitize::Config.merge(Sanitize::Config::RELAXED, remove_contents: false)
          style = %(<style>a { font-family: "<img src=x onerror=alert(1)>" }</style>)

          {
            "<math><mtext>#{style}</mtext></math>" => "math",
            "<svg><foreignObject>#{style}</foreignObject></svg>" => "svg",
            "<svg><math><foreignObject>#{style}</foreignObject></math></svg>" => "svg > math"
          }.each do |html, selector|
            element = Nokogiri::HTML5.fragment(html).at_css(selector)
            element.unlink

            Sanitize.node!(element, config)
            _(element.to_html).must_equal "<#{element.name}></#{element.name}>"
          end
        end
      end

      describe "when the given node is a document and <html> isn't allowlisted" do
        it "should raise a Sanitize::Error" do
          doc = Nokogiri::HTML5.parse("foo")
          _(proc { @s.node!(doc) }).must_raise Sanitize::Error
        end
      end
    end
  end

  describe "class methods" do
    describe ".document" do
      it "should sanitize an HTML document with the given config" do
        html = '<!doctype html><html><b>Lo<!-- comment -->rem</b> <a href="pants" title="foo">ipsum</a> <a href="http://foo.com/"><strong>dolor</strong></a> sit<br/>amet <script>alert("hello world");</script></html>'
        _(Sanitize.document(html, elements: ["html"]))
          .must_equal "<html>Lorem ipsum dolor sit amet </html>"
      end
    end

    describe ".fragment" do
      it "should sanitize an HTML fragment with the given config" do
        html = '<b>Lo<!-- comment -->rem</b> <a href="pants" title="foo">ipsum</a> <a href="http://foo.com/"><strong>dolor</strong></a> sit<br/>amet <script>alert("hello world");</script>'
        _(Sanitize.fragment(html, elements: ["strong"]))
          .must_equal "Lorem ipsum <strong>dolor</strong> sit amet "
      end
    end

    describe ".node!" do
      it "should sanitize a Nokogiri::XML::Node with the given config" do
        doc = Nokogiri::HTML5.parse('<b>Lo<!-- comment -->rem</b> <a href="pants" title="foo">ipsum</a> <a href="http://foo.com/"><strong>dolor</strong></a> sit<br/>amet <script>alert("hello world");</script>')
        frag = doc.fragment

        doc.xpath("/html/body/node()").each { |node| frag << node }

        Sanitize.node!(frag, elements: ["strong"])
        _(frag.to_html).must_equal "Lorem ipsum <strong>dolor</strong> sit amet "
      end
    end
  end

  private

  def nest_html_content(html_content, depth)
    "#{"<span>" * depth}#{html_content}#{"</span>" * depth}"
  end
end
