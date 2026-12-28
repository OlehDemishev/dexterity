import SwiftUI
import DexterityCore

/// "While": the conditions of a rule (#108, ADR-0053). Each says a variable is, or is not, a value; all must hold for the rule to
/// run. Variables are named switches that rules set and test, such as "navigation" for H J K L that move the cursor.
struct ConditionListEditor: View {
    @EnvironmentObject var editor: RuleEditorModel
    let ruleID: UUID
    @Binding var draft: RuleDraft

    var body: some View {
        if draft.conditions.isEmpty {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                Text("The rule always works. Add a condition to make it work only while a variable is on, or off, or has a value.",
                     comment: "Rule editor, under the heading “While”: no conditions yet. A variable is a named switch that rules set and test.")
                    .font(.system(size: 13))
                    .foregroundStyle(Look.quiet)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                addButton
            }
        }
        ForEach(draft.conditions) { item in
            ConditionRow(
                names: editor.variableNames(for: ruleID),
                condition: Binding(
                    get: { item.condition },
                    set: { newValue in draft.updateCondition(id: item.id) { _ in newValue } }
                ),
                remove: { draft.removeCondition(id: item.id) }
            )
        }
        if !draft.conditions.isEmpty { addButton }
    }

    private var addButton: some View {
        Button("Add Condition") { draft.addCondition() }
            .buttonStyle(LookButtonStyle())
            .fixedSize()
            .help(Text("Make the rule work only while a variable is, or is not, a value", comment: "Help tag of the Add Condition button in the rule editor."))
    }
}

private struct ConditionRow: View {
    let names: [String]
    @Binding var condition: RuleCondition
    let remove: () -> Void

    var body: some View {
        // One line where it fits; in a narrow card the variable above, what it is compared with below.
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 6) {
                variable
                test
                removeButton
            }
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 6) { variable }
                HStack(spacing: 6) {
                    test
                    Spacer(minLength: 0)
                    removeButton
                }
            }
        }
    }

    @ViewBuilder private var variable: some View {
        TextField("Variable", text: $condition.variable, prompt: Text("Name of the variable", comment: "Prompt of a condition's variable field in the rule editor."))
            .labelsHidden()
            .frame(minWidth: 120, idealWidth: 140, maxWidth: .infinity)
            .layoutPriority(1)
            .help(Text(verbatim: condition.variable))
        if !names.isEmpty {
            Menu {
                ForEach(names, id: \.self) { name in
                    Button(name) { condition.variable = name }
                }
            } label: {
                Label("Variables of your rules", systemImage: "list.bullet").labelStyle(.iconOnly)
            }
            .menuIndicator(.hidden)
            .fixedSize()
            .help(Text("Choose a variable your rules already use", comment: "Help tag of the menu of variable names in the rule editor."))
        }
    }

    @ViewBuilder private var test: some View {
        Picker("Is or is not", selection: $condition.isNegated) {
            Text("is", comment: "Condition of a rule: the variable is this value. Between the variable's name and its value.").tag(false)
            Text("is not", comment: "Condition of a rule: the variable is not this value. Between the variable's name and its value.").tag(true)
        }
        .labelsHidden()
        .fixedSize()
        TextField("Value", text: $condition.value, prompt: Text("Value", comment: "Prompt of a condition's value field in the rule editor."))
            .labelsHidden()
            .frame(width: 80)
            .help(Text(verbatim: condition.value))
        Menu {
            // The stored values: the same words in every language.
            Button(VariableRules.on) { condition.value = VariableRules.on }
            Button(VariableRules.off) { condition.value = VariableRules.off }
        } label: {
            Label("Common values", systemImage: "chevron.down").labelStyle(.iconOnly)
        }
        .menuIndicator(.hidden)
        .fixedSize()
    }

    private var removeButton: some View {
        Button(role: .destructive, action: remove) {
            Label("Remove condition", systemImage: "minus.circle").labelStyle(.iconOnly)
        }
        .buttonStyle(.borderless)
        .help("Remove")
    }
}

/// The name of a variable, with a menu of the names other rules use, for the actions that set or switch one.
struct VariableNameField: View {
    @EnvironmentObject var editor: RuleEditorModel
    let ruleID: UUID
    @Binding var name: String

    var body: some View {
        HStack(spacing: 6) {
            TextField("Variable", text: $name, prompt: Text("Name of the variable", comment: "Prompt of a condition's variable field in the rule editor."))
                .labelsHidden()
                .help(Text(verbatim: name))
            let names = editor.variableNames(for: ruleID)
            if !names.isEmpty {
                Menu {
                    ForEach(names, id: \.self) { candidate in
                        Button(candidate) { name = candidate }
                    }
                } label: {
                    Label("Variables of your rules", systemImage: "list.bullet").labelStyle(.iconOnly)
                }
                .menuIndicator(.hidden)
                .fixedSize()
                .help(Text("Choose a variable your rules already use", comment: "Help tag of the menu of variable names in the rule editor."))
            }
        }
    }
}
