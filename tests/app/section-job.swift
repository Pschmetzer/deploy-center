// What a Settings section shows after a call (SectionJob.swift).
import Foundation

@MainActor func suite_section_job() {
    let job = SectionJob()
    job.say("done")
    expect("section job: a success is not red", [job.message ?? "", "\(job.failed)"], ["done", "false"])
    job.fail("no")
    expect("section job: a failure is", [job.message ?? "", "\(job.failed)"], ["no", "true"])
}
