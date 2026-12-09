package atif.conformance

import kyo.*

/** Enums that travel as plain JSON strings rather than Kyo's default `{"Case":{}}` encoding. */
object Wire:

    def stringEnum[A](values: IArray[A])(name: A => String): Schema[A] =
        Schema.stringSchema.transform { s =>
            values.find(v => name(v) == s) match
                case Some(v) => v
                case None    => throw IllegalArgumentException(s"unknown value '$s', expected one of ${values.map(name).mkString(", ")}")
        }(name)

end Wire
