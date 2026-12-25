# frozen_string_literal: true

require "nokogiri"

require_relative "sanitize/version"
require_relative "sanitize/config"
require_relative "sanitize/config/default"
require_relative "sanitize/config/restricted"
require_relative "sanitize/config/basic"
require_relative "sanitize/config/relaxed"
require_relative "sanitize/css"
require_relative "sanitize/transformers/clean_cdata"
require_relative "sanitize/transformers/clean_comment"
require_relative "sanitize/transformers/clean_css"
require_relative "sanitize/transformers/clean_doctype"
require_relative "sanitize/transformers/clean_element"
require_relative "sanitize/transformers/clean_processing_instruction"

class Sanitize
  attr_reader :config

  # Matches one or more control characters that should be removed from HTML
  # before parsing, as defined by the HTML living standard.
  #
  # -   https://html.spec.whatwg.org/multipage/parsing.html#preprocessing-the-input-stream
  # -   https://infra.spec.whatwg.org/#control
  REGEX_HTML_CONTROL_CHARACTERS = /[\u0001-\u0008\u000b\u000e-\u001f\u007f-\u009f]+/u

  # Matches one or more non-characters that should be removed from HTML before
  # parsing, as defined by the HTML living standard.
  #
  # -   https://html.spec.whatwg.org/multipage/parsing.html#preprocessing-the-input-stream
  # -   https://infra.spec.whatwg.org/#noncharacter
  REGEX_HTML_NON_CHARACTERS = /[\ufdd0-\ufdef\ufffe\uffff\u{1fffe}\u{1ffff}\u{2fffe}\u{2ffff}\u{3fffe}\u{3ffff}\u{4fffe}\u{4ffff}\u{5fffe}\u{5ffff}\u{6fffe}\u{6ffff}\u{7fffe}\u{7ffff}\u{8fffe}\u{8ffff}\u{9fffe}\u{9ffff}\u{afffe}\u{affff}\u{bfffe}\u{bffff}\u{cfffe}\u{cffff}\u{dfffe}\u{dffff}\u{efffe}\u{effff}\u{ffffe}\u{fffff}\u{10fffe}\u{10ffff}]+/u

  # Matches an attribute value that could be treated by a browser as a URL with
  # a protocol prefix, such as "http:" or "javascript:". Any string of zero or
  # more characters followed by a colon is considered a match, even if the colon
  # is encoded as an entity and even if it's an incomplete entity (which IE6 and
  # Opera will still parse).
  REGEX_PROTOCOL = /\A\s*([^\/#]*?)(?::|&#0*58|&#x0*3a)/i

  # Matches one or more characters that should be stripped from HTML before
  # parsing. This is a combination of `REGEX_HTML_CONTROL_CHARACTERS` and
  # `REGEX_HTML_NON_CHARACTERS`.
  #
  # https://html.spec.whatwg.org/multipage/parsing.html#preprocessing-the-input-stream
  REGEX_UNSUITABLE_CHARS = /(?:#{REGEX_HTML_CONTROL_CHARACTERS}|#{REGEX_HTML_NON_CHARACTERS})/u

  #--
  # Class Methods
  #++

  # Returns a sanitized copy of the given full _html_ document, using the
  # settings in _config_ if specified.
  #
  # When sanitizing a document, the `<html>` element must be allowlisted or an
  # error will be raised. If this is undesirable, you should probably use
  # {#fragment} instead.
  def self.document(html, config = {})
    Sanitize.new(config).document(html)
  end

  # Returns a sanitized copy of the given _html_ fragment, using the settings in
  # _config_ if specified.
  def self.fragment(html, config = {})
    Sanitize.new(config).fragment(html)
  end

  # Sanitizes the given `Nokogiri::XML::Node` instance and all its children.
  def self.node!(node, config = {})
    Sanitize.new(config).node!(node)
  end

  # Aliases for pre-3.0.0 backcompat.
  class << Sanitize
    # @deprecated Use {.document} instead.
    alias_method :clean_document, :document

    # @deprecated Use {.fragment} instead.
    alias_method :clean, :fragment

    # @deprecated Use {.node!} instead.
    alias_method :clean_node!, :node!
  end

  #--
  # Instance Methods
  #++

  # Returns a new Sanitize object initialized with the settings in _config_.
  def initialize(config = {})
    @config = Config.merge(Config::DEFAULT, config)

    @transformers = Array(@config[:transformers]).dup

    # Default transformers always run at the end of the chain, after any custom
    # transformers.
    @transformers << Transformers::CleanElement.new(@config)
    @transformers << Transformers::CleanComment

    if @config[:elements].include?("style")
      scss = Sanitize::CSS.new(config)
      @transformers << Transformers::CSS::CleanElement.new(scss)
    end

    if @config[:attributes].values.any? { |attr| attr.include?("style") }
      scss ||= Sanitize::CSS.new(config)
      @transformers << Transformers::CSS::CleanAttribute.new(scss)
    end

    @transformers << Transformers::CleanDoctype
    @transformers << Transformers::CleanCDATA
    @transformers << Transformers::CleanProcessingInstruction

    @transformer_config = {config: @config}
  end

  # Returns a sanitized copy of the given _html_ document.
  #
  # When sanitizing a document, the `<html>` element must be allowlisted or an
  # error will be raised. If this is undesirable, you should probably use
  # {#fragment} instead.
  def document(html)
    return "" unless html

    doc = Nokogiri::HTML5.parse(preprocess(html), **@config[:parser_options])
    node!(doc)
    to_html(doc)
  end

  # @deprecated Use {#document} instead.
  alias_method :clean_document, :document

  # Returns a sanitized copy of the given _html_ fragment.
  def fragment(html)
    return "" unless html

    frag = Nokogiri::HTML5.fragment(preprocess(html), **@config[:parser_options])
    node!(frag)
    to_html(frag)
  end

  # @deprecated Use {#fragment} instead.
  alias_method :clean, :fragment

  # Sanitizes the given `Nokogiri::XML::Node` and all its children, modifying it
  # in place.
  #
  # If _node_ is a `Nokogiri::XML::Document`, the `<html>` element must be
  # allowlisted or an error will be raised.
  def node!(node)
    raise ArgumentError unless node.is_a?(Nokogiri::XML::Node)

    if node.is_a?(Nokogiri::XML::Document)
      unless @config[:elements].include?("html")
        raise Error, 'When sanitizing a document, "<html>" must be allowlisted.'
      end
    end

    node_allowlist = Set.new
    parent = node.parent unless node.is_a?(Nokogiri::XML::Document)

    if parent
      previous_sibling = node.previous_sibling
      next_sibling = node.next_sibling
    end

    transform = proc { |n| transform_node!(n, node_allowlist) }
    removal = traverse(node, &transform)

    # If the node was removed or replaced (such as when it's a non-allowlisted
    # element whose children were moved into its parent), the nodes that took
    # its place haven't been sanitized yet, so traverse them too.
    if removal
      traverse_replacement(removal.parent, removal.previous_sibling, removal.next_sibling, &transform)
    elsif parent && node.parent != parent
      # The node was removed or replaced by a custom transformer, so we only
      # know which siblings surrounded it before traversal. If either has also
      # been removed, err on the side of caution and traverse from the beginning
      # or to the end of the parent's children.
      traverse_replacement(parent, previous_sibling, next_sibling, &transform)
    end

    node
  end

  # @deprecated Use {#node!} instead.
  alias_method :clean_node!, :node!

  private

  # Preprocesses HTML before parsing to remove undesirable Unicode chars.
  def preprocess(html)
    html = html.to_s.dup

    if html.encoding == Encoding::UTF_8
      html.scrub! unless html.valid_encoding?
    else
      html.encode!(Encoding::UTF_8,
        invalid: :replace,
        undef: :replace)
    end

    html.gsub!(REGEX_UNSUITABLE_CHARS, "")
    html
  end

  # Removes the children of _node_ if it's an HTML element whose text is
  # serialized without escaping, such as `<xmp>`, and its text contains an end
  # tag that would close the element early, since anything after the end tag
  # would be parsed as markup.
  #
  # An HTML parser never produces an element like this, but one can be created
  # programmatically, such as by adding text to an element before passing it
  # to {#node!}.
  def remove_unsafe_unescaped_text!(node)
    return unless node.element? && node.namespace.nil?

    end_tag_regex = Transformers::CleanElement::UNESCAPED_TEXT_END_TAGS[node.name]
    return unless end_tag_regex&.match?(node.content)

    node.children.unlink
  end

  # Returns the node at which to resume traversing the children of _parent_
  # after CleanElement removed one of them, described by _removal_, which was
  # preceded by _prev_ when traversal reached it. The nodes that took its place
  # must be traversed, as must any siblings that a transformer moved it past
  # before it was removed.
  def resume_after_removal(parent, prev, removal, stop, &block)
    first = removal.previous_sibling ? removal.previous_sibling.next_sibling : parent.child

    # Nothing was moved, so traversal can resume at the nodes that took the
    # removed node's place.
    return first if removal.previous_sibling == prev

    # A transformer moved the node or its previous sibling, so resume after the
    # previous sibling. If the nodes that took the removed node's place won't
    # be reached from there, traverse them first.
    resume = (prev&.parent == parent) ? prev.next_sibling : parent.child

    unless first == removal.next_sibling
      reached = false
      sibling = resume

      while sibling && sibling != stop
        break reached = true if sibling == first
        sibling = sibling.next_sibling
      end

      traverse_replacement(parent, removal.previous_sibling, removal.next_sibling, &block) unless reached
    end

    resume
  end

  def to_html(node)
    node.to_html(preserve_newline: true)
  end

  # Runs each transformer on the given _node_. If the node was removed by the
  # `CleanElement` transformer, returns a {Transformers::CleanElement::Removal}
  # describing where it was. Otherwise returns `nil`.
  def transform_node!(node, node_allowlist)
    removal = nil

    @transformers.each do |transformer|
      # Since transform_node! may be called in a tight loop to process thousands
      # of items, we can optimize both memory and CPU performance by:
      #
      # 1. Reusing the same config hash for each transformer
      # 2. Directly assigning values to hash instead of using merge!. Not only
      # does merge! create a new hash, it is also 2.6x slower:
      # https://github.com/JuanitoFatas/fast-ruby#hashmerge-vs-hashmerge-code
      config = @transformer_config
      config[:is_allowlisted] = config[:is_whitelisted] = node_allowlist.include?(node)
      config[:node] = node
      config[:node_name] = node.name.downcase
      config[:node_allowlist] = config[:node_whitelist] = node_allowlist

      result = transformer.call(**config)

      if result.is_a?(Transformers::CleanElement::Removal)
        removal = result
      elsif result.is_a?(Hash)
        result_allowlist = result[:node_allowlist] || result[:node_whitelist]

        if result_allowlist.respond_to?(:each)
          node_allowlist.merge(result_allowlist)
        end
      end
    end

    removal
  end

  # Performs top-down traversal of the given node, operating first on the node
  # itself, then traversing each child (if any) in order. Returns the result of
  # yielding the node itself.
  def traverse(node, &block)
    result = yield node

    child = node.child

    unless child.nil?
      traverse_siblings(node, child, nil, &block)
      remove_unsafe_unescaped_text!(node)
    end

    result
  end

  # Traverses the nodes in _parent_ that took the place of a node that was
  # removed or replaced, which are the nodes between _previous_sibling_ and
  # _next_sibling_. If either sibling is `nil` or is no longer in _parent_, the
  # range extends to the beginning or end of _parent_'s children.
  def traverse_replacement(parent, previous_sibling, next_sibling, &block)
    first = (previous_sibling&.parent == parent) ? previous_sibling.next_sibling : parent.child
    stop = (next_sibling&.parent == parent) ? next_sibling : nil

    traverse_siblings(parent, first, stop, &block)

    # Text that took the node's place may have made the parent's text unsafe.
    remove_unsafe_unescaped_text!(parent)
  end

  # Traverses _node_ and each of its following siblings in _parent_, stopping
  # before _stop_ or after the last sibling if _stop_ is `nil`.
  def traverse_siblings(parent, node, stop, &block)
    while node && node != stop
      prev = node.previous_sibling
      removal = traverse(node, &block)

      node = if node.parent == parent
        node.next_sibling
      elsif removal&.parent == parent
        resume_after_removal(parent, prev, removal, stop, &block)
      else
        # The node was unlinked or reparented, so traverse the previous node's
        # next sibling, or the parent's first child if there is no previous
        # node or it was also moved to a different parent. If CleanElement
        # removed the node after a transformer moved it to a different parent,
        # first traverse the nodes that took its place there.
        traverse_replacement(removal.parent, removal.previous_sibling, removal.next_sibling, &block) if removal
        (prev&.parent == parent) ? prev.next_sibling : parent.child
      end
    end
  end

  class Error < StandardError; end
end
