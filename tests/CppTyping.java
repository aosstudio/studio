package org.aosstudio.tests;

import com.intellij.textmate.joni.JoniRegexFactory;
import org.jetbrains.plugins.textmate.TextMateService;
import org.jetbrains.plugins.textmate.language.syntax.lexer.TextMateHighlightingLexer;
import org.jetbrains.plugins.textmate.language.syntax.lexer.TextMateSyntaxMatcherImpl;
import org.jetbrains.plugins.textmate.language.syntax.selector.TextMateSelectorWeigherImpl;
import org.jetbrains.plugins.textmate.regex.CaffeineCachingRegexProvider;
import org.jetbrains.plugins.textmate.regex.RegexFacade;
import org.jetbrains.plugins.textmate.regex.RegexFactory;
import org.jetbrains.plugins.textmate.regex.TextMateString;

// Measure text sent to the regex engine, independent of runner speed.
final class CppTyping implements RegexFactory {
    private final JoniRegexFactory delegate = new JoniRegexFactory();
    private int characters;

    @Override
    public RegexFacade regex(CharSequence pattern) {
        return delegate.regex(pattern);
    }

    @Override
    public TextMateString string(CharSequence text) {
        characters += text.length();
        return delegate.string(text);
    }

    void check() {
        var cpp = TextMateService.getInstance().getLanguageDescriptorByFileName("typing.cpp");
        var matcher = new TextMateSyntaxMatcherImpl(new CaffeineCachingRegexProvider(this), new TextMateSelectorWeigherImpl());
        var lexer = new TextMateHighlightingLexer(cpp, matcher, -1);
        var code = new StringBuilder("namespace demo {\n");
        for (int i = 0; i < 64; i++) {
            code.append("int value").append(i).append(" = 0;\n");
        }
        code.append("}\n");
        int offset = code.indexOf("value32");
        int full = scan(lexer, code.toString());
        int letter = scan(lexer, code.insert(offset, 'x').toString());
        int newline = scan(lexer, code.insert(offset, '\n').toString());
        // The changed lines must be parsed, but neither edit should replay most of the namespace.
        if (letter == 0 || newline == 0 || Math.max(letter, newline) >= full / 2) {
            throw new AssertionError("C++ regex input in characters: full=" + full + ", letter=" + letter + ", newline=" + newline);
        }
    }

    private int scan(TextMateHighlightingLexer lexer, String text) {
        characters = 0;
        lexer.start(text);
        while (lexer.getTokenType() != null) lexer.advance();
        return characters;
    }
}
