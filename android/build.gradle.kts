import org.gradle.api.artifacts.repositories.MavenArtifactRepository

allprojects {
    repositories {
        google()
        mavenCentral()
        // Kotlin artifacts live on Maven Central; avoid probing Google for these groups.
        withType<MavenArtifactRepository>().configureEach {
            if (url.host == "dl.google.com") {
                content { excludeGroupByRegex("org[.]jetbrains.*") }
            }
        }
    }
}

val newBuildDir: Directory =
    rootProject.layout.buildDirectory
        .dir("../../build")
        .get()
rootProject.layout.buildDirectory.value(newBuildDir)

subprojects {
    val newSubprojectBuildDir: Directory = newBuildDir.dir(project.name)
    project.layout.buildDirectory.value(newSubprojectBuildDir)
}
subprojects {
    project.evaluationDependsOn(":app")
}

tasks.register<Delete>("clean") {
    delete(rootProject.layout.buildDirectory)
}
