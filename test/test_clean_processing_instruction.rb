# frozen_string_literal: true

require_relative "common"

describe "Sanitize::Transformers::CleanProcessingInstruction" do
  make_my_diffs_pretty!
  parallelize_me!

  # An HTML parser never produces a processing instruction, but one can be
  # created programmatically before a node is passed to `Sanitize#node!`.
  before do
    @frag = Nokogiri::HTML5.fragment("<b>foo</b>")
    @pi = Nokogiri::XML::ProcessingInstruction.new(@frag.document, "x", "><img src=x onerror=alert(1)>")
    @frag.at_css("b") << @pi
  end

  it "should remove processing instructions" do
    Sanitize.node!(@frag, Sanitize::Config::RESTRICTED)
    _(@frag.to_html).must_equal "<b>foo</b>"
  end

  it "should remove processing instructions even if they're allowlisted" do
    Sanitize.node!(@frag, Sanitize::Config.merge(Sanitize::Config::RESTRICTED,
      transformers: ->(env) { {node_allowlist: [env[:node]]} if env[:node].processing_instruction? }))

    _(@frag.to_html).must_equal "<b>foo</b>"
  end

  it "should empty a processing instruction that doesn't have a parent" do
    @pi.unlink
    Sanitize.node!(@pi, Sanitize::Config::RESTRICTED)

    _(@pi.content).must_equal ""
  end
end
