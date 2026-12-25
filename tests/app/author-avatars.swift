// The initials of the people with waiting commits (AuthorAvatars.swift).
import Foundation

func suite_author_avatars() {
    expect("avatars: two words", AuthorAvatars.initials("Ann Meyer"), "AM")
    expect("avatars: a login with a dash", AuthorAvatars.initials("ann-meyer"), "AM")
    expect("avatars: one word", AuthorAvatars.initials("ann"), "AN")
    expect("avatars: a number is not a name part", AuthorAvatars.initials("ann-42"), "AN")
    expect("avatars: the same tint each time", AuthorAvatars.tint("ann", of: 6), AuthorAvatars.tint("ann", of: 6))
    expect("avatars: nobody, nothing said", AuthorAvatars.sentence([]) == nil, true)
    expect("avatars: the rest is counted", AuthorAvatars.sentence(["a", "b", "c", "d", "e"])?.contains(L(" and 2 more", " und 2 weiteren")) ?? false, true)
}
