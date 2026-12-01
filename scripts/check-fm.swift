// Usage: swift scripts/check-fm.swift
// Reports whether the FoundationModels developer API is usable on this machine.
import Foundation
import FoundationModels

let model = SystemLanguageModel.default
print("on-device:", model.availability)
print("pcc:      ", PrivateCloudComputeLanguageModel().availability)

guard model.isAvailable else { exit(1) }
let session = LanguageModelSession(
    model: model,
    instructions: "You are a translation engine. Translate the user's text into Simplified Chinese. Output only the translation."
)
let start = Date()
let reply = try await session.respond(to: "Joint genotyping improves the sensitivity of variant calling.")
print("reply:    ", reply.content)
print("seconds:  ", String(format: "%.2f", Date().timeIntervalSince(start)))
print("context:  ", model.contextSize)
