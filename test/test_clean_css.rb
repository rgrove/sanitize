# frozen_string_literal: true

require_relative "common"

describe "Sanitize::Transformers::CSS::CleanAttribute" do
  make_my_diffs_pretty!
  parallelize_me!

  before do
    @s = Sanitize.new(Sanitize::Config::RELAXED)
  end

  it "should sanitize CSS properties in style attributes" do
    _(@s.fragment(%[
      <div style="color: #fff; width: expression(alert(1)); /* <-- evil! */"></div>
    ].strip)).must_equal %(
      <div style="color: #fff;  /* &lt;-- evil! */"></div>
    ).strip
  end

  it "should remove the style attribute if the sanitized CSS is empty" do
    _(@s.fragment('<div style="width: expression(alert(1))"></div>'))
      .must_equal "<div></div>"
  end
end

describe "Sanitize::Transformers::CSS::CleanElement" do
  make_my_diffs_pretty!
  parallelize_me!

  before do
    @s = Sanitize.new(Sanitize::Config::RELAXED)
  end

  it "should sanitize CSS stylesheets in <style> elements" do
    html = %[
      <style>@import url(evil.css);
      /* Yay CSS! */
      .foo { color: #fff; }
      #bar { background: url(yay.jpg); bogus: wtf; }
      .evil { width: expression(xss()); }

      @media screen (max-width:480px) {
        .foo { width: 400px; }
        #bar:not(.baz) { height: 100px; }
      }
      </style>
    ].strip

    _(@s.fragment(html)).must_equal %[
      <style>
      /* Yay CSS! */
      .foo { color: #fff; }
      #bar { background: url(yay.jpg);  }
      .evil {  }

      @media screen (max-width:480px) {
        .foo { width: 400px; }
        #bar:not(.baz) { height: 100px; }
      }
      </style>
    ].strip
  end

  it "should remove the <style> element if the sanitized CSS is empty" do
    _(@s.fragment("<style></style>")).must_equal ""
  end

  # An HTML parser always produces lowercase element names, but an element with
  # an uppercase name can be created programmatically. Nokogiri would escape
  # its text, but browsers wouldn't unescape it, so the `;` in `&lt;` would
  # end a declaration that Sanitize saw as continuing.
  it "should serialize the CSS in an HTML <style> element with an uppercase name without escaping it" do
    frag = Nokogiri::HTML5.fragment("<div></div>")
    style = frag.document.create_element("STYLE")
    style << Nokogiri::XML::Text.new("p { font-family: a <position:fixed }", frag.document)
    frag.at_css("div") << style
    @s.node!(frag)

    _(frag.to_html).must_equal "<div><style>p { font-family: a <position:fixed }</style></div>"
  end

  # Nokogiri serializes an element in a namespace other than HTML, MathML, or
  # SVG as if it were an HTML element but escapes its text.
  it "should serialize the CSS in a <style> element in an unsupported namespace without escaping it" do
    ["http://www.w3.org/1999/xhtml", "urn:x"].each do |namespace|
      style = Nokogiri::HTML5::Document.new.create_element("style")
      style.add_namespace_definition(nil, namespace)
      style << Nokogiri::XML::Text.new("p { font-family: a <position:fixed }", style.document)
      @s.node!(style)

      _(style.to_html).must_equal "<style>p { font-family: a <position:fixed }</style>"
    end
  end

  # Nokogiri serializes an element without a parent without its namespace, so
  # browsers would parse a detached MathML or SVG `<style>` element as an HTML
  # `<style>` element and wouldn't unescape its text.
  it "should serialize the CSS in a MathML or SVG <style> element without a parent without escaping it" do
    ["math", "svg"].each do |root|
      frag = Nokogiri::HTML5.fragment("<#{root}><style>p { font-family: a &lt;position:fixed }</style></#{root}>")
      style = frag.at_css("style").unlink
      @s.node!(style)

      _(style.to_html).must_equal "<style>p { font-family: a <position:fixed }</style>"
    end
  end
end
