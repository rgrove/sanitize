# frozen_string_literal: true

class Sanitize
  module Transformers
    # Removes processing instructions, which aren't part of HTML.
    #
    # An HTML parser never produces a processing instruction node, but one can
    # be created programmatically before a node is passed to {Sanitize#node!}.
    # Nokogiri's HTML5 serializer omits the processing instruction's target and
    # doesn't escape its content, so content containing a `>` character would
    # be parsed as markup. Processing instructions are removed even if they're
    # allowlisted, since they can't be serialized safely. A processing
    # instruction without a parent (such as one passed to {Sanitize#node!})
    # can't be removed, so it's emptied instead.
    CleanProcessingInstruction = lambda do |env|
      node = env[:node]
      return unless node.type == Nokogiri::XML::Node::PI_NODE

      if node.parent.nil?
        node.content = ""
      else
        node.unlink
      end
    end
  end
end
